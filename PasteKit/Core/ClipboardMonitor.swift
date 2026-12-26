//
//  ClipboardMonitor.swift
//  PasteKit
//
//  轮询 changeCount 判断剪贴板是否变化。一次轮询只是一次属性读取，
//  空闲时 CPU 占用可以忽略；真正的读取只在变化发生时做一次。
//
//  记录之前先过一遍隐私判定：密码管理器标记、应用黑名单、暂停模式。
//

import AppKit
import Foundation

struct CapturedPayload: Sendable {
    var kind: ClipboardKind
    var body: String
    var rawBody: String?
    var imagePNG: Data?
    var sourceApp: String?
    var sourceBundle: String?
    var isSanitized: Bool
    var fingerprint: String
    /// 富文本原文（.rtf / .html），用于「保留格式粘贴」
    var richData: Data? = nil
    var richType: RichTextKind? = nil
}

/// 捕获时需要的全部配置快照。由 AppEnvironment 注入，
/// 让监控器不直接依赖 Preferences / CapturePolicy 单例。
struct CaptureConfiguration: Sendable {
    var blockedBundleIDs: Set<String> = []
    var isPaused: Bool = false
    var trackSourceApp: Bool = true
    var preserveRichText: Bool = true
    var sanitizerRules: SanitizerRules = .default
}

@MainActor
final class ClipboardMonitor {

    /// 剪贴板变化回调，始终在主线程
    var onCapture: ((CapturedPayload) -> Void)?

    /// 提供当前的隐私与消毒配置。由 AppEnvironment 注入。
    var configuration: () -> CaptureConfiguration = { CaptureConfiguration() }

    private static let maxTextBytes = 512_000
    /// 图片数据上限 64MB：足够容纳 5K 截图的 TIFF，又不至于让一次复制拖垮内存
    nonisolated static let maxImageBytes = 64 * 1024 * 1024
    /// 富文本原文上限 1MB，避免把大段 HTML 复制一份进磁盘
    private static let maxRichTextBytes = 1_048_576

    /// 剪贴板里的图片是否可以进入处理管线
    nonisolated static func acceptsImage(data: Data) -> Bool {
        !data.isEmpty && data.count <= maxImageBytes
    }

    /// 轮询间隔：350ms 足够及时，空闲时也只是一次属性读取
    private static let pollInterval: TimeInterval = 0.35
    private static let pollTolerance: TimeInterval = 0.12

    private var timer: Timer?
    private var lastChangeCount: Int
    private var suppressedCount: Int = -1

    init() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    isolated deinit {
        timer?.invalidate()
    }

    func start() {
        guard timer == nil else { return }
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        timer.tolerance = Self.pollTolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 我们自己写入剪贴板时调用，避免把回填的内容又记一遍
    func suppressNextChange() {
        suppressedCount = NSPasteboard.general.changeCount
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard count != suppressedCount else { return }
        guard let payload = capture(from: pasteboard) else { return }
        onCapture?(payload)
    }

    // MARK: - 抓取

    private func capture(from pasteboard: NSPasteboard) -> CapturedPayload? {
        let types = (pasteboard.types ?? []).map(\.rawValue)
        let configuration = configuration()

        // 隐私判定：任何时候都要先问一次，暂停模式下连读都不读
        let source = frontmostApp()
        if let reason = PasteboardPrivacy.ignoreReason(
            types: types,
            sourceBundleID: source?.bundle,
            blockedBundleIDs: configuration.blockedBundleIDs,
            isPaused: configuration.isPaused
        ) {
            DebugLog.write("ignore capture: \(reason.label)")
            return nil
        }

        let recordedSource = configuration.trackSourceApp ? source : nil

        if let payload = captureFile(from: pasteboard, types: types, source: recordedSource) {
            return payload
        }
        if let payload = captureText(from: pasteboard, source: recordedSource, configuration: configuration) {
            return payload
        }
        return captureImage(from: pasteboard, source: recordedSource)
    }

    private func captureFile(
        from pasteboard: NSPasteboard,
        types: [String],
        source: (name: String, bundle: String?)?
    ) -> CapturedPayload? {
        guard types.contains(NSPasteboard.PasteboardType.fileURL.rawValue),
              let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return nil }
        let body = urls.map(\.absoluteString).joined(separator: "\n")
        return CapturedPayload(
            kind: .file,
            body: body,
            rawBody: nil,
            imagePNG: nil,
            sourceApp: source?.name,
            sourceBundle: source?.bundle,
            isSanitized: false,
            fingerprint: Fingerprint.make(kind: .file, body: body, imageData: nil)
        )
    }

    private func captureText(
        from pasteboard: NSPasteboard,
        source: (name: String, bundle: String?)?,
        configuration: CaptureConfiguration
    ) -> CapturedPayload? {
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard text.utf8.count <= Self.maxTextBytes else { return nil }
        let rich = richText(from: pasteboard, enabled: configuration.preserveRichText)
        return makeTextPayload(
            text,
            source: source,
            rich: rich,
            rules: configuration.sanitizerRules
        )
    }

    private func captureImage(
        from pasteboard: NSPasteboard,
        source: (name: String, bundle: String?)?
    ) -> CapturedPayload? {
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else { return nil }
        guard Self.acceptsImage(data: data) else {
            DebugLog.write("ignore capture: 图片过大 \(data.count) 字节")
            return nil
        }
        return CapturedPayload(
            kind: .image,
            body: "",
            rawBody: nil,
            imagePNG: data,
            sourceApp: source?.name,
            sourceBundle: source?.bundle,
            isSanitized: false,
            // 指纹要解码图片，交给后台队列算，别卡主线程
            fingerprint: ""
        )
    }

    /// 抓取富文本原文。RTF 优先（体积小、粘贴还原度高），其次 HTML。
    private func richText(from pasteboard: NSPasteboard, enabled: Bool) -> (data: Data, kind: RichTextKind)? {
        guard enabled else { return nil }
        if let rtf = pasteboard.data(forType: .rtf), rtf.count <= Self.maxRichTextBytes {
            return (rtf, .rtf)
        }
        if let html = pasteboard.data(forType: .html), html.count <= Self.maxRichTextBytes {
            return (html, .html)
        }
        return nil
    }

    private func makeTextPayload(
        _ text: String,
        source: (name: String, bundle: String?)?,
        rich: (data: Data, kind: RichTextKind)?,
        rules: SanitizerRules
    ) -> CapturedPayload {
        var kind = ClipboardKind.text
        var body = text
        var rawBody: String?
        var sanitized = false

        if URLSanitizer.looksLikeURL(text) {
            kind = .link
            if let result = URLSanitizer.sanitize(text, rules: rules) {
                body = result.sanitized
                rawBody = text
                sanitized = result.changed
            }
        }

        return CapturedPayload(
            kind: kind,
            body: body,
            rawBody: rawBody,
            imagePNG: nil,
            sourceApp: source?.name,
            sourceBundle: source?.bundle,
            isSanitized: sanitized,
            fingerprint: Fingerprint.make(kind: kind, body: body, imageData: nil),
            richData: rich?.data,
            richType: rich?.kind
        )
    }

    /// 前台应用。即使不记录来源也要拿到 bundle id，供黑名单判定使用。
    private func frontmostApp() -> (name: String, bundle: String?)? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        guard app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return (app.localizedName ?? "", app.bundleIdentifier)
    }
}

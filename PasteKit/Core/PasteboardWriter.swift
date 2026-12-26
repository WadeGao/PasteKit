//
//  PasteboardWriter.swift
//  PasteKit
//
//  把一条历史写回剪贴板；可选地在目标应用里触发一次 ⌘V。
//
//  写回时有两种取向：
//  · 纯文本：只写 .string，粘到哪都干净，不会带来源网站的字体和背景色；
//  · 保留格式：若当初存下了 .rtf / .html 原文，一并写回，由目标应用自己挑。
//

import AppKit
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PasteboardWriter {

    struct Options: Equatable {
        /// 使用消毒前的原始链接
        var original: Bool = false
        /// 只写纯文本，丢弃富文本格式
        var plainText: Bool = false

        static let `default` = Options()
    }

    /// 写回剪贴板。
    @discardableResult
    static func write(
        _ item: ClipboardItem,
        store: HistoryStore,
        options: Options = .default,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        switch item.kind {
        case .text, .link:
            // 列表里存的可能是截断后的预览，粘贴时读完整正文
            let text: String
            if options.original, let raw = item.rawBody {
                text = raw
            } else {
                text = store.fullBody(id: item.id) ?? item.body
            }
            guard !text.isEmpty else { return false }
            pasteboard.clearContents()

            // 先声明富文本类型，再写纯文本：富文本应用会优先取到格式，
            // 纯文本目标仍然拿得到 .string。
            if !options.plainText,
               let richURL = store.blobStore.richURL(for: item),
               let richKind = item.richType {
                do {
                    let data = try Data(contentsOf: richURL)
                    pasteboard.setData(data, forType: richKind.pasteboardType)
                } catch {
                    // 富文本文件丢了就退回纯文本，不打断粘贴
                    DebugLog.write("paste: 读取富文本失败 \(richURL.lastPathComponent): \(error)")
                }
            }
            pasteboard.setString(text, forType: .string)

        case .image:
            guard let url = store.blobStore.rawImageURL(for: item) else { return false }
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                DebugLog.write("paste: 读取图片失败 \(url.lastPathComponent): \(error)")
                return false
            }
            // TIFF 是未压缩大图，5K 截图能有几十 MB；交给 pasteboard 按需来取，
            // 别在按 ⏎ 的瞬间同步转码把主线程卡住。
            pasteboard.clearContents()
            return pasteboard.writeObjects([makeImagePasteboardItem(pngData: data)])

        case .file:
            let urls = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { return false }
            pasteboard.clearContents()
            if options.plainText {
                // 纯文本模式下写路径，粘到终端 / 输入框里正好可用
                let paths = urls.map(\.path).joined(separator: "\n")
                pasteboard.setString(paths, forType: .string)
            } else {
                return pasteboard.writeObjects(urls as [NSURL])
            }
        }

        return true
    }

    /// 片段总是纯文本，直接写字符串。
    @discardableResult
    static func write(snippet: Snippet) -> Bool {
        write(text: snippet.body)
    }

    @discardableResult
    static func write(text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return true
    }

    /// 把内容投递到刚才那个应用。
    ///
    /// 两件事必须做对，否则表现就是「按了 ⏎ 但什么都没粘上」：
    /// 1. **等面板真的收起来**再发 ⌘V。面板收起的动画是 0.09s，
    ///    太早发键会被 PasteKit 自己吃掉（它还是最前面的应用）。
    /// 2. **显式把原应用切回前台**。菜单栏应用激活后系统不一定把焦点还回去，
    ///    这里按 bundle id 找回来并激活，再等它拿到键盘焦点。
    static func deliverToFrontmostApp(bundleID: String?, delay: TimeInterval = 0.16) {
        // 没有辅助功能权限时 CGEvent 发不出去，会静默失败
        guard AccessibilityService.isTrusted else {
            DebugLog.write("paste: 未获得辅助功能权限，只复制不粘贴")
            return
        }
        DebugLog.write("paste: 计划投递到 \(bundleID ?? "<前台应用>")，延迟 \(delay)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let target = bundleID.flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
            }
            guard let target else {
                DebugLog.write("paste: 找不到目标应用，直接发送 ⌘V")
                simulateCommandV(to: nil)
                return
            }
            if !target.isActive {
                target.activate()
                DebugLog.write("paste: 激活 \(bundleID ?? "?") -> active=\(target.isActive)")
            }
            // 直接投递到目标进程：不依赖「谁在前台」，也绕开激活动画的时序
            DebugLog.write("paste: 发送 ⌘V 到 pid \(target.processIdentifier)")
            simulateCommandV(to: target.processIdentifier)
        }
    }

    /// 合成一次 ⌘V。
    ///
    /// 有目标进程时用 `postToPid`：事件直接交给那个应用，
    /// 不依赖「谁在前台」，也不会被激活动画的时序影响——这是粘贴失败的常见原因。
    private static func simulateCommandV(to pid: pid_t?) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        source.localEventsSuppressionInterval = 0
        let keyCode: CGKeyCode = 0x09 // V
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand

        if let pid {
            down.postToPid(pid)
            up.postToPid(pid)
        } else {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    /// 构造按需提供数据的剪贴板项（PNG 直接给，TIFF 等目标应用要了再转）
    static func makeImagePasteboardItem(pngData: Data) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setDataProvider(ImagePasteboardProvider(pngData: pngData), forTypes: [.png, .tiff])
        return item
    }

    /// 把 PNG 转成 TIFF。只在目标应用明确索取 TIFF 时才调用。
    static func tiffData(fromPNG pngData: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// 按需向剪贴板提供图片数据：PNG 直接给，TIFF 等目标应用要了再转。
private final class ImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {

    private let pngData: Data

    init(pngData: Data) {
        self.pngData = pngData
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        switch type {
        case .png:
            item.setData(pngData, forType: .png)
        case .tiff:
            if let tiff = PasteboardWriter.tiffData(fromPNG: pngData) {
                item.setData(tiff, forType: .tiff)
            }
        default:
            break
        }
    }
}

//
//  SnapshotMode.swift
//  PasteKit
//
//  离屏渲染面板/设置界面为 PNG，用于设计走查。
//  只在启动参数带 --snapshot 时生效，正常运行完全不参与。
//

import SwiftUI
import AppKit

@MainActor
enum SnapshotMode {

    static var isActive = false

    /// 截图时替代系统材质的一块底色（近似 popover 材质）
    static var solidBackground: NSColor {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(srgbHex: isDark ? 0x3A322A : 0xEFE9DF)
    }

    static var outputDirectory: URL?

    static var initialSection: SettingsSection = .general
    static var initialExpandedRules: Set<String> = []

    @MainActor
    static func runIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flagIndex = arguments.firstIndex(of: "--snapshot"),
              arguments.indices.contains(flagIndex + 1) else { return }

        isActive = true
        let directory = URL(fileURLWithPath: arguments[flagIndex + 1])
        outputDirectory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        render()
        NSApp.terminate(nil)
    }

    @MainActor
    private static func render() {
        guard let outputDirectory else { return }

        // 截图时临时放一条示例自定义规则，用于核对规则行的排版（渲染完立即还原）
        let originalRules = Preferences.shared.userRules
        if originalRules.isEmpty {
            Preferences.shared.userRules = [
                UserRule(domain: "bilibili.com", params: ["spm_id_from", "vd_source"], keep: ["p"]),
            ]
        }
        defer { Preferences.shared.userRules = originalRules }

        let store = makeSampleStore()
        let model = HistoryModel(store: store)
        model.prepareForDisplay()
        // 截图不该反映本机有没有授予辅助功能权限
        model.canAutoPaste = true

        // 默认选中一条「已消毒」的链接，展示 URL 消毒详情
        if let sanitizedLink = model.items.first(where: { $0.kind == .link && $0.isSanitized }) {
            model.select(id: sanitizedLink.id)
        }

        let wideLayout = PanelLayoutStore(showsInspector: true)
        let panel = HistoryPanelView(
            model: model,
            layout: wideLayout,
            searchReference: SearchFieldReference(),
            store: store,
            onActivate: { _, _ in },
            onTogglePin: { _ in },
            onDelete: { _ in },
            onOpenLink: { _ in },
            onOpenSettings: {}
        )
        let wideSize = wideLayout.panelSize
        render(panel, size: wideSize, name: "panel", in: outputDirectory)
        render(panel, size: wideSize, name: "panel-dark", in: outputDirectory, appearance: .darkAqua)

        // 文本记录：展示长文本预览与等宽排版
        if let textItem = model.items.first(where: { $0.kind == .text && $0.lineCount > 1 }) {
            model.select(id: textItem.id)
            render(panel, size: wideSize, name: "panel-text", in: outputDirectory)
        }

        // 图片记录：展示大图预览与 OCR 文字卡片
        if let imageItem = model.items.first(where: { $0.kind == .image }) {
            model.select(id: imageItem.id)
            render(panel, size: wideSize, name: "panel-image", in: outputDirectory)
        }

        // 片段模式：列表 + 编辑器
        model.filter = .snippets
        if let firstSnippet = model.filteredSnippets.first {
            model.selectSnippet(id: firstSnippet.id)
        }
        render(panel, size: wideSize, name: "panel-snippets", in: outputDirectory)
        render(panel, size: wideSize, name: "panel-snippets-dark", in: outputDirectory, appearance: .darkAqua)

        // 标签筛选：只看 #工作
        model.selectedTag = "工作"
        if let first = model.filteredSnippets.first {
            model.selectSnippet(id: first.id)
        }
        render(panel, size: wideSize, name: "panel-snippets-tag", in: outputDirectory)
        model.selectedTag = nil
        model.filter = .all

        // 窄版单栏形态
        let narrowLayout = PanelLayoutStore(showsInspector: false)
        let narrowPanel = HistoryPanelView(
            model: model,
            layout: narrowLayout,
            searchReference: SearchFieldReference(),
            store: store,
            onActivate: { _, _ in },
            onTogglePin: { _ in },
            onDelete: { _ in },
            onOpenLink: { _ in },
            onOpenSettings: {}
        )
        model.prepareForDisplay()
        model.canAutoPaste = true
        render(narrowPanel, size: narrowLayout.panelSize, name: "panel-compact", in: outputDirectory)
        render(narrowPanel, size: narrowLayout.panelSize, name: "panel-compact-dark", in: outputDirectory, appearance: .darkAqua)

        // 空状态
        let emptyStore = makeEmptyStore()
        let emptyModel = HistoryModel(store: emptyStore)
        emptyModel.prepareForDisplay()
        let emptyPanel = HistoryPanelView(
            model: emptyModel,
            layout: PanelLayoutStore(showsInspector: true),
            searchReference: SearchFieldReference(),
            store: emptyStore,
            onActivate: { _, _ in },
            onTogglePin: { _ in },
            onDelete: { _ in },
            onOpenLink: { _ in },
            onOpenSettings: {}
        )
        render(emptyPanel, size: CGSize(width: Metric.panelWidth, height: Metric.panelHeight), name: "panel-empty", in: outputDirectory)

        // 设置窗口：三个页面各来一张
        for section in SettingsSection.allCases {
            initialSection = section
            initialExpandedRules = section == .builtinRules ? ["amazon"] : []
            let name = "settings-\(section)"
            let view = SettingsView().background { VisualEffectBackground(material: .sidebar) }
            render(view, size: CGSize(width: Metric.settingsWidth, height: Metric.settingsHeight), name: name, in: outputDirectory)
            render(view, size: CGSize(width: Metric.settingsWidth, height: Metric.settingsHeight), name: name + "-dark", in: outputDirectory, appearance: .darkAqua)
        }
        initialSection = .general
    }

    private static func render<V: View>(
        _ view: V,
        size: CGSize,
        name: String,
        in directory: URL,
        appearance: NSAppearance.Name = .aqua
    ) {
        let resolved = NSAppearance(named: appearance)
        NSApp.appearance = resolved
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = resolved
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = size

        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    // MARK: - 样例数据

    @MainActor
    private static func makeSampleStore() -> HistoryStore {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PasteKitSnapshot", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        let store = try! HistoryStore(directory: directory)

        let now = Date()
        let samples: [(ClipboardKind, String, String?, String, String?, Bool)] = [
            (.link, "https://www.bilibili.com/video/BV1GJ411x7h7?p=1", "https://www.bilibili.com/video/BV1GJ411x7h7?p=1&spm_id_from=333.999&vd_source=abc", "Safari", "com.apple.Safari", true),
            (.text, "明天上午十点，老地方见。", nil, "微信", "com.tencent.xinWeChat", false),
            (.text, "SELECT id, body, created_at FROM items WHERE pinned = 0 ORDER BY updated_at DESC LIMIT 200;", nil, "Xcode", "com.apple.dt.Xcode", false),
            (.link, "https://github.com/exelban/stats/releases", nil, "Chrome", "com.google.Chrome", false),
            (.text, "The design is not just what it looks like. The design is how it works.", nil, "Notes", "com.apple.Notes", false),
            (.text, "npm install --save-dev typescript @types/node", nil, "Terminal", "com.apple.Terminal", false),
            (.file, "file:///Users/wade/Desktop/XCode/PasteKit/README.md", nil, "Finder", "com.apple.finder", false),
            (.text, "会议纪要：\n1. 面板默认出现在屏幕上方三分之一处\n2. 快捷键支持自定义\n3. 消毒规则支持按域名维护", nil, "备忘录", "com.apple.Notes", false),
            (.text, "0x5F3759DF", nil, "Xcode", "com.apple.dt.Xcode", false),
            (.link, "https://sspai.com/post/79042", "https://sspai.com/post/79042?utm_source=wechat&utm_medium=social&utm_campaign=share", "Safari", "com.apple.Safari", true),
        ]

        for (offset, sample) in samples.enumerated() {
            var payload = CapturedPayload(
                kind: sample.0,
                body: sample.1,
                rawBody: sample.2,
                imagePNG: nil,
                sourceApp: sample.3,
                sourceBundle: sample.4,
                isSanitized: sample.5,
                fingerprint: Fingerprint.make(kind: sample.0, body: sample.1, imageData: nil)
            )
            payload.body = sample.1
            _ = store.insert(payload)
            _ = offset
        }

        // 一条图片记录（带 OCR 结果，用于展示「图片里的文字」卡片）
        if let imageData = makeSampleImage() {
            var payload = CapturedPayload(
                kind: .image,
                body: "",
                rawBody: nil,
                imagePNG: imageData,
                sourceApp: "截图",
                sourceBundle: nil,
                isSanitized: false,
                fingerprint: Fingerprint.make(kind: .image, body: "", imageData: imageData)
            )
            payload.imagePNG = imageData
            if let item = store.insert(payload) {
                store.setOCRText("Q4 营收 ¥1,284,000\n环比 +18.4%\n主要来自订阅收入", for: item.id)
            }
        }

        // 常用片段
        _ = store.saveSnippet(Snippet(title: "工作邮箱", body: "wade@example.com", group: "常用", tags: ["工作", "常用"]))
        _ = store.saveSnippet(Snippet(
            title: "发票抬头",
            body: "公司名称：某某科技有限公司\n税号：91310000XXXXXXXXXX",
            group: "常用",
            tags: ["财务"]
        ))
        _ = store.saveSnippet(Snippet(
            title: "代码审查 Prompt",
            body: "请审查下面这段代码，重点关注：\n1. 边界条件\n2. 错误处理\n3. 命名与可读性",
            group: "Prompt",
            tags: ["Prompt", "工作"]
        ))

        _ = now
        return store
    }

    @MainActor
    private static func makeEmptyStore() -> HistoryStore {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PasteKitSnapshotEmpty", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        return try! HistoryStore(directory: directory)
    }

    private static func makeSampleImage() -> Data? {
        let size = NSSize(width: 480, height: 300)
        let image = NSImage(size: size)
        image.lockFocus()
        let gradient = NSGradient(colors: [
            NSColor(srgbHex: 0x2B3A4A),
            NSColor(srgbHex: 0x6E5B4A),
            NSColor(srgbHex: 0xC0603C),
        ])
        gradient?.draw(in: NSRect(origin: .zero, size: size), angle: -35)
        NSColor.white.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 40, y: 60, width: 180, height: 12), xRadius: 6, yRadius: 6).fill()
        NSBezierPath(roundedRect: NSRect(x: 40, y: 92, width: 260, height: 12), xRadius: 6, yRadius: 6).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

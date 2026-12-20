//
//  Theme.swift
//  PasteKit
//
//  macOS 原生视觉度量与材质桥接：遵循 Apple HIG，采用系统语义色与系统材质，
//  自动适应浅色 / 深色模式、系统强调色与辅助功能对比度设置。
//

import SwiftUI
import AppKit

// MARK: - 颜色辅助

extension Color {

    /// 用 sRGB 十六进制构造（保留供 SnapshotMode 等兼容使用）
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(srgbHex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(srgbHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

// MARK: - 规则名展示

enum RuleNameDisplay {

    /// `SanitizeResult.matchedRule` 是面向调试的内部标识（如 "Builtin:Global"），
    /// 测试直接断言它的值，所以只在展示时转成用户读得懂的名字。
    static func title(for matchedRule: String?) -> String? {
        guard let matchedRule else { return nil }
        // 长前缀优先，"Builtin:Global" 才不会被当成普通的 "Builtin:<站点>"
        let match = prefixes
            .filter { matchedRule.hasPrefix($0.prefix) }
            .max { $0.prefix.count < $1.prefix.count }
        guard let match else { return matchedRule }
        let name = String(matchedRule.dropFirst(match.prefix.count))
        return name.isEmpty ? match.title : match.title + name
    }

    private static let prefixes: [(prefix: String, title: String)] = [
        (prefix: "Builtin:Global", title: "通用规则"),
        (prefix: "Builtin:", title: ""),
        (prefix: "Redirect:", title: "跳转链接 · "),
        (prefix: "User:", title: "自定义规则 · "),
    ]
}

// MARK: - 尺寸度量

enum Metric {

    static let panelWidth: CGFloat = 760
    static let panelHeight: CGFloat = 484
    /// 窄版单栏形态
    static let narrowPanelWidth: CGFloat = 400
    static let narrowPanelHeight: CGFloat = 540
    static let panelCorner: CGFloat = 14
    static let panelTopInset: CGFloat = 96
    /// 从菜单栏图标弹出时，面板顶边与菜单栏下沿的间距
    static let panelMenuBarGap: CGFloat = 5

    static let listPaneWidth: CGFloat = 316
    static let rowHeight: CGFloat = 50
    static let rowCorner: CGFloat = 8
    static let gutter: CGFloat = 10
    static let contentInset: CGFloat = 8

    static let headerHeight: CGFloat = 46
    static let filterHeight: CGFloat = 36
    static let footerHeight: CGFloat = 30

    static let settingsWidth: CGFloat = 740
    static let settingsHeight: CGFloat = 590
    static let sidebarWidth: CGFloat = 192
}

// MARK: - 原生材质

struct VisualEffectBackground: NSViewRepresentable {

    var material: NSVisualEffectView.Material = .popover
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState

    func makeNSView(context: Context) -> NSView {
        // 离屏截图模式下无桌面可模糊，使用系统原生窗口背景色
        if SnapshotMode.isActive {
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            return view
        }
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = state
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if SnapshotMode.isActive {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            return
        }
        guard let effectView = view as? NSVisualEffectView else { return }
        effectView.material = material
        effectView.blendingMode = blending
        effectView.state = state
    }
}

//
//  PanelLayout.swift
//  PasteKit
//
//  面板的两种形态（宽版双栏 / 窄版单栏）与弹出位置计算。
//  这里只有纯展示状态和纯几何计算，不碰任何业务逻辑，方便单测。
//

import SwiftUI
import AppKit

@MainActor
@Observable
final class PanelLayoutStore {

    private static let defaultsKey = "panelShowsInspector"

    /// 是否展开右侧预览。false 时面板收成窄版单栏。
    var showsInspector: Bool

    init(showsInspector: Bool? = nil) {
        if let showsInspector {
            self.showsInspector = showsInspector
        } else {
            self.showsInspector = UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true
        }
    }

    var panelSize: CGSize {
        showsInspector
            ? CGSize(width: Metric.panelWidth, height: Metric.panelHeight)
            : CGSize(width: Metric.narrowPanelWidth, height: Metric.narrowPanelHeight)
    }

    func toggle() {
        setShowsInspector(!showsInspector)
    }

    func setShowsInspector(_ shown: Bool) {
        guard showsInspector != shown else { return }
        showsInspector = shown
        UserDefaults.standard.set(shown, forKey: Self.defaultsKey)
    }
}

// MARK: - 弹出位置

enum PanelGeometry {

    /// 面板在屏幕坐标系中的 frame。
    ///
    /// - `anchor` 非空时（点菜单栏图标）：面板**顶部中心**与图标中心对齐，顶边在图标下沿留 `menuBarGap`。
    ///   这与 `NSPopover` 的默认行为一致（先居中、再收进屏幕），也是 Magpie / Stats 的表现。
    /// - `anchor` 为空时（全局热键）：在可见区域上方居中，距顶 `topInset`。
    ///
    /// 两种情形都会把结果收进 `visibleFrame`，留 `edgeInset` 的余量，避免贴边时探出屏幕。
    static func frame(
        panelSize: CGSize,
        anchor: NSRect?,
        visibleFrame: NSRect,
        topInset: CGFloat = Metric.panelTopInset,
        menuBarGap: CGFloat = Metric.panelMenuBarGap,
        edgeInset: CGFloat = 8
    ) -> NSRect {
        let x: CGFloat
        let topY: CGFloat

        if let anchor {
            x = anchor.midX - panelSize.width / 2
            topY = min(anchor.minY - menuBarGap, visibleFrame.maxY)
        } else {
            x = visibleFrame.midX - panelSize.width / 2
            topY = visibleFrame.maxY - topInset
        }

        var origin = NSPoint(x: x.rounded(), y: (topY - panelSize.height).rounded())

        let minX = visibleFrame.minX + edgeInset
        let maxX = visibleFrame.maxX - panelSize.width - edgeInset
        let minY = visibleFrame.minY + edgeInset
        // 顶边不额外留余量：贴着菜单栏弹出时面板顶边就该到可见区域顶端
        let maxY = visibleFrame.maxY - panelSize.height

        // 屏幕比面板还小时不强行夹取，否则会把 origin 推到负值区间
        if minX <= maxX { origin.x = min(max(origin.x, minX), maxX) }
        if minY <= maxY { origin.y = min(max(origin.y, minY), maxY) }

        return NSRect(origin: origin, size: panelSize)
    }

    /// 切换形态时保持视觉锚点不动：顶部中心与顶边固定，只改变尺寸。
    static func resizedFrame(
        current: NSRect,
        newSize: CGSize,
        visibleFrame: NSRect,
        edgeInset: CGFloat = 8
    ) -> NSRect {
        let x = current.midX - newSize.width / 2
        var origin = NSPoint(x: x.rounded(), y: (current.maxY - newSize.height).rounded())

        let minX = visibleFrame.minX + edgeInset
        let maxX = visibleFrame.maxX - newSize.width - edgeInset
        let minY = visibleFrame.minY + edgeInset
        let maxY = visibleFrame.maxY - newSize.height

        if minX <= maxX { origin.x = min(max(origin.x, minX), maxX) }
        if minY <= maxY { origin.y = min(max(origin.y, minY), maxY) }

        return NSRect(origin: origin, size: newSize)
    }
}

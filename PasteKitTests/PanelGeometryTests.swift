//
//  PanelGeometryTests.swift
//  PasteKitTests
//
//  面板弹出位置与形态切换的几何计算。
//

import Foundation
import AppKit
import Testing
@testable import PasteKit

@Suite("面板定位")
struct PanelGeometryTests {

    /// 一块 1440×900 的屏幕，菜单栏 25pt 高
    private let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private var visibleFrame: NSRect {
        NSRect(x: 0, y: 0, width: 1440, height: 875)
    }

    /// 状态栏图标：右上角，宽 24、高 22，顶边在屏幕顶端
    private var statusItemRect: NSRect {
        NSRect(x: 1300, y: 878, width: 24, height: 22)
    }

    private let wide = CGSize(width: 760, height: 484)
    private let narrow = CGSize(width: 400, height: 540)

    @Test("点击菜单栏图标时顶部中心与图标中心对齐")
    func anchorsToStatusItem() {
        // 图标居中偏右，两侧都留得下 760pt 宽的面板
        let icon = NSRect(x: 700, y: 878, width: 24, height: 22)
        let frame = PanelGeometry.frame(
            panelSize: wide,
            anchor: icon,
            visibleFrame: visibleFrame
        )

        // 顶部中心与图标中心对齐，而不是右边缘对齐（后者会让宽面板明显偏左）
        #expect(abs(frame.midX - icon.midX) <= 0.5)

        // 顶边落在菜单栏下沿往下 `menuBarGap` 处，而不是屏幕中间
        let expectedTop = min(icon.minY - Metric.panelMenuBarGap, visibleFrame.maxY)
        #expect(frame.maxY == expectedTop)
        #expect(frame.maxY > visibleFrame.midY)
        #expect(frame.minY >= visibleFrame.minY)
        #expect(frame.size == wide)
    }

    @Test("图标贴近屏幕最右侧时，居中会让面板出界，必须内收")
    func recentersWhenIconIsAtRightEdge() {
        let frame = PanelGeometry.frame(
            panelSize: wide,
            anchor: statusItemRect,
            visibleFrame: visibleFrame
        )

        // 面板仍在屏幕内
        #expect(frame.maxX <= visibleFrame.maxX)
        #expect(frame.minX >= visibleFrame.minX)
        // 且尽可能地靠近图标中心（已经被夹到最右）
        #expect(abs(frame.maxX - (visibleFrame.maxX - 8)) <= 0.5)
    }

    @Test("热键唤起时在可见区域上方居中")
    func centersForHotkey() {
        let frame = PanelGeometry.frame(
            panelSize: wide,
            anchor: nil,
            visibleFrame: visibleFrame
        )

        #expect(abs(frame.midX - visibleFrame.midX) <= 0.5)
        #expect(frame.maxY == visibleFrame.maxY - Metric.panelTopInset)
    }

    @Test("靠近屏幕左边缘时不会探出屏幕")
    func clampsToLeftEdge() {
        let leftIcon = NSRect(x: 2, y: 878, width: 24, height: 22)
        let frame = PanelGeometry.frame(
            panelSize: wide,
            anchor: leftIcon,
            visibleFrame: visibleFrame
        )

        #expect(frame.minX >= visibleFrame.minX)
        #expect(frame.maxX <= visibleFrame.maxX)
    }

    @Test("图标位于屏幕最右端时面板仍在可见区域内")
    func clampsToRightEdge() {
        let rightIcon = NSRect(x: visibleFrame.maxX - 24, y: 878, width: 24, height: 22)
        let frame = PanelGeometry.frame(
            panelSize: wide,
            anchor: rightIcon,
            visibleFrame: visibleFrame
        )

        #expect(frame.maxX <= visibleFrame.maxX)
        #expect(frame.minX >= visibleFrame.minX)
    }

    @Test("图标在可见区域内时，顶边与图标下沿保持固定间隙")
    func keepsGapWhenAnchorIsBelowMenuBar() {
        // 有些场景下锚点会落在 visibleFrame 内（例如外接屏未占满菜单栏）
        let innerIcon = NSRect(x: 600, y: 800, width: 24, height: 22)
        let frame = PanelGeometry.frame(
            panelSize: narrow,
            anchor: innerIcon,
            visibleFrame: visibleFrame
        )

        #expect(frame.maxY == innerIcon.minY - Metric.panelMenuBarGap)
        #expect(abs(frame.midX - innerIcon.midX) <= 0.5)
    }

    @Test("面板比屏幕还宽时不会产生负的原点")
    func handlesOversizedPanel() {
        let huge = CGSize(width: 2000, height: 1200)
        let frame = PanelGeometry.frame(
            panelSize: huge,
            anchor: statusItemRect,
            visibleFrame: visibleFrame
        )

        #expect(frame.size == huge)
        #expect(frame.origin.x.isFinite)
        #expect(frame.origin.y.isFinite)
    }

    @Test("贴菜单栏切换形态时顶部中心保持不动")
    func keepsTopCenterWhenResizingAnchored() {
        let anchored = PanelGeometry.frame(
            panelSize: wide,
            anchor: statusItemRect,
            visibleFrame: visibleFrame
        )
        let resized = PanelGeometry.resizedFrame(
            current: anchored,
            newSize: narrow,
            visibleFrame: visibleFrame
        )

        #expect(abs(resized.midX - anchored.midX) <= 0.5)
        #expect(resized.maxY == anchored.maxY)
        #expect(resized.size == narrow)
    }

    @Test("热键唤起时切换形态保持顶部中心不动")
    func keepsTopCenterWhenResizingCentered() {
        let centered = PanelGeometry.frame(
            panelSize: wide,
            anchor: nil,
            visibleFrame: visibleFrame
        )
        let resized = PanelGeometry.resizedFrame(
            current: centered,
            newSize: narrow,
            visibleFrame: visibleFrame
        )

        #expect(abs(resized.midX - centered.midX) <= 0.5)
        #expect(resized.maxY == centered.maxY)
    }
}

@Suite("面板形态")
@MainActor
struct PanelLayoutStoreTests {

    @Test("展开预览时用宽版尺寸，收起时用窄版尺寸")
    func sizesMatchMode() {
        let store = PanelLayoutStore(showsInspector: true)
        #expect(store.panelSize.width == Metric.panelWidth)
        #expect(store.panelSize.height == Metric.panelHeight)

        store.setShowsInspector(false)
        #expect(store.panelSize.width == Metric.narrowPanelWidth)
        #expect(store.panelSize.height == Metric.narrowPanelHeight)
    }

    @Test("toggle 在两个形态之间来回切换")
    func toggleFlips() {
        let store = PanelLayoutStore(showsInspector: false)
        store.toggle()
        #expect(store.showsInspector)
        store.toggle()
        #expect(!store.showsInspector)
    }

    @Test("窄版宽度落在状态栏工具的常见量级")
    func narrowSizeIsCompact() {
        #expect(Metric.narrowPanelWidth >= 320)
        #expect(Metric.narrowPanelWidth <= 460)
        #expect(Metric.narrowPanelHeight > Metric.narrowPanelWidth)
    }
}

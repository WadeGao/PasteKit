//
//  MenuBarIconTests.swift
//  PasteKitTests
//
//  菜单栏图标的尺寸与可绘制性。外接屏裁切问题的回归测试。
//

import AppKit
import Testing
@testable import PasteKit

@Suite("菜单栏图标")
struct MenuBarIconTests {

    @Test("图标是固定 18×18 画布，不随符号固有尺寸变化")
    func fixedCanvasSize() throws {
        let image = try #require(MenuBarIcon.make())
        #expect(image.size.width == 18)
        #expect(image.size.height == 18)
    }

    @Test("图标为模板图，跟随菜单栏明暗自动反色")
    func isTemplate() throws {
        let image = try #require(MenuBarIcon.make())
        #expect(image.isTemplate)
    }

    @Test("画布不超出菜单栏图标的标准高度区间")
    func canvasFitsMenuBar() {
        // macOS 菜单栏在无刘海/带刘海/外接屏下的可用高度约为 22–32pt，
        // 图标必须落在其中，才能保证任何一块屏幕上都不被裁切
        #expect(MenuBarIcon.canvasSize.height >= 16)
        #expect(MenuBarIcon.canvasSize.height <= 22)
        #expect(MenuBarIcon.canvasSize.width == MenuBarIcon.canvasSize.height)
    }

    @Test("选用的符号在系统里存在")
    func symbolExists() {
        #expect(NSImage(systemSymbolName: MenuBarIcon.symbolName, accessibilityDescription: nil) != nil)
    }

    @Test("同时提供 1x 与 2x 位图，避免外接屏下采样发虚")
    func hasMultipleRepresentations() throws {
        let image = try #require(MenuBarIcon.make())
        let pixelSizes = image.representations.map { "\($0.pixelsWide)x\($0.pixelsHigh)" }
        #expect(pixelSizes.contains("18x18"))
        #expect(pixelSizes.contains("36x36"))
    }

    @Test("所有位图的逻辑尺寸都是 18×18pt")
    func representationsShareLogicalSize() throws {
        let image = try #require(MenuBarIcon.make())
        #expect(image.size == MenuBarIcon.canvasSize)
        for rep in image.representations {
            #expect(rep.size == MenuBarIcon.canvasSize)
        }
    }
}

//
//  MenuBarIcon.swift
//  PasteKit
//
//  菜单栏图标。单独抽出来是因为「在外接屏上被裁切」这类问题
//  只能靠固定画布 + 固定像素位图来根治，而尺寸是可以单测的。
//

import AppKit

enum MenuBarIcon {

    /// 画布尺寸（点）。菜单栏图标的标准高度约 18pt，
    /// 方形画布能保证在不同菜单栏高度（内置屏 / 带刘海 / 外接屏）下都不被裁切。
    static let canvasSize = NSSize(width: 18, height: 18)

    /// 位图缩放系数。显式按 2x 渲染，避免系统在缩放显示器上重新采样导致发虚或被裁。
    static let bitmapScale: CGFloat = 2

    /// 使用的 SF Symbol。
    ///
    /// 对比过 `doc.on.clipboard`（双页叠放）与 `list.clipboard`：
    /// 前者在 18pt 下细节糊成一团，后者的横线在小尺寸下依然清晰可辨。
    static let symbolName = "list.clipboard"

    static let symbolPointSize: CGFloat = 15

    /// 生成模板图（跟随菜单栏明暗自动反色）。
    ///
    /// 三个关键点：
    /// 1. **显式位图**：`NSImage(size:flipped:drawingHandler:)` 是延迟绘制，
    ///    没有位图表示，交给状态栏后尺寸由系统推断，外接屏上容易被切边。
    ///    这里直接画进 `NSBitmapImageRep`，尺寸与像素都确定。
    /// 2. **多分辨率**：同时提供 1x 与 2x。内置屏（2x）用 36px、外接屏（1x）用 18px，
    ///    两边都是原生像素，不需要系统重采样。
    /// 3. **固定画布**：无论符号固有尺寸如何，输出永远是 18×18pt。
    static func make() -> NSImage? {
        make(paused: false)
    }

    /// paused 为 true 时把图标画淡，配合「记录已暂停」的提示。
    static func make(paused: Bool) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: "PasteKit")?
            .withSymbolConfiguration(configuration) else { return nil }

        let image = NSImage(size: canvasSize)
        for scale in [CGFloat(1), bitmapScale] {
            guard let rep = renderRepresentation(symbol: symbol, scale: scale, paused: paused) else { return nil }
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }

    /// 把符号画进指定倍率的位图。
    static func renderRepresentation(symbol: NSImage, scale: CGFloat, paused: Bool = false) -> NSBitmapImageRep? {
        let pixelWidth = Int((canvasSize.width * scale).rounded())
        let pixelHeight = Int((canvasSize.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else { return nil }

        rep.size = canvasSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        // 等比缩放并居中，留 0.5pt 余量避免抗锯齿吃掉边缘
        let inset = NSRect(origin: .zero, size: canvasSize).insetBy(dx: 0.5, dy: 0.5)
        let symbolSize = symbol.size
        if symbolSize.width > 0, symbolSize.height > 0 {
            let fit = min(inset.width / symbolSize.width,
                          inset.height / symbolSize.height,
                          1.0)
            let drawn = NSSize(width: symbolSize.width * fit,
                               height: symbolSize.height * fit)
            let origin = NSPoint(x: inset.midX - drawn.width / 2,
                                 y: inset.midY - drawn.height / 2)
            // 暂停时降低不透明度，一眼能看出当前没有在记录
            symbol.draw(in: NSRect(origin: origin, size: drawn),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: paused ? 0.38 : 1.0)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

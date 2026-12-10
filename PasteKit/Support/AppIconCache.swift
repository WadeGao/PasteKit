//
//  AppIconCache.swift
//  PasteKit
//
//  来源应用的图标缓存。应用名字常常很长（「Google Chrome」「Visual Studio Code」），
//  一行里塞不下还挤掉了真正有用的时间信息，所以列表里改用 16pt 小图标，
//  完整名字放在 tooltip 与右侧详情里。
//

import AppKit

@MainActor
enum AppIconCache {

    /// 图标尺寸（pt）。列表行高 34pt，16pt 既不抢眼也认得出来。
    static let size: CGFloat = 16

    /// 位图倍率。与菜单栏图标同理：显式位图比延迟绘制更可控，缩放屏上也更清晰。
    private static let scale: CGFloat = 2

    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    /// 按 bundle id 取应用图标；取不到返回 nil（调用方回退到文字）。
    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = cache[bundleID] { return cached }
        guard !missing.contains(bundleID) else { return nil }

        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        guard let resized = resized(icon) else {
            missing.insert(bundleID)
            return nil
        }
        cache[bundleID] = resized
        return resized
    }

    /// 缩到固定画布，避免每行都让系统重采样一张 512pt 的图标。
    private static func resized(_ image: NSImage) -> NSImage? {
        let pixelSide = Int((size * scale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: size, height: size)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: size, height: size),
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: NSSize(width: size, height: size))
        result.addRepresentation(rep)
        return result
    }
}

//
//  ThumbnailView.swift
//  PasteKit
//
//  图片缩略图与预览加载器。异步解码 + NSCache，滚动时不掉帧，也不阻塞主线程。
//

import SwiftUI
import AppKit
import ImageIO

final class ThumbnailLoader {

    static let shared = ThumbnailLoader()

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "io.wadegao.pastekit.thumbnails", qos: .userInitiated, attributes: .concurrent)

    private init() {
        cache.countLimit = 180
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    private func cacheKey(for url: URL, maxPixel: CGFloat) -> NSString {
        let bucket = max(64, Int((maxPixel / 64.0).rounded(.up) * 64.0))
        return "\(url.absoluteString)#\(bucket)" as NSString
    }

    func cached(for url: URL, maxPixel: CGFloat = 64) -> NSImage? {
        cache.object(forKey: cacheKey(for: url, maxPixel: maxPixel))
    }

    func load(_ url: URL, maxPixel: CGFloat) async -> NSImage? {
        let key = cacheKey(for: url, maxPixel: maxPixel)
        if let cached = cache.object(forKey: key) { return cached }
        let image: NSImage? = await withCheckedContinuation { continuation in
            queue.async {
                let result = Self.decode(url: url, maxPixel: maxPixel)
                continuation.resume(returning: result)
            }
        }
        if let image {
            let cost = Int(image.size.width * image.size.height * 4)
            cache.setObject(image, forKey: key, cost: cost)
        }
        return image
    }

    /// 同步读取（仅用于离屏渲染，正常运行时一律走异步）
    func loadSynchronously(_ url: URL, maxPixel: CGFloat) -> NSImage? {
        let key = cacheKey(for: url, maxPixel: maxPixel)
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = Self.decode(url: url, maxPixel: maxPixel) else { return nil }
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    static func pixelDimensions(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    private static func decode(url: URL, maxPixel: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 32),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

struct ThumbnailView: View {

    let url: URL?
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 6
    var isSelected: Bool = false

    @State private var image: NSImage?

    var body: some View {
        let requestPixel = size * 2.2
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(0.06))
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: size * 0.42, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isSelected ? Color.white.opacity(0.35) : Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .task(id: url) {
                guard let url else { image = nil; return }
                if let cached = ThumbnailLoader.shared.cached(for: url, maxPixel: requestPixel) {
                    image = cached
                    return
                }
                if SnapshotMode.isActive {
                    image = ThumbnailLoader.shared.loadSynchronously(url, maxPixel: requestPixel)
                    return
                }
                image = await ThumbnailLoader.shared.load(url, maxPixel: requestPixel)
            }
    }
}

struct ImageDetailPreview: View {

    let rawURL: URL?
    let fallbackURL: URL?
    /// 下方还要显示 OCR 文字时，把图片压矮一些，避免正文被挤出可视区
    var maxHeight: CGFloat = 190

    @State private var image: NSImage?
    @State private var pixelSize: CGSize?

    private var targetURL: URL? { rawURL ?? fallbackURL }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(10)
                } else if targetURL == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 22, weight: .light))
                        Text("原图文件已不可用")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: maxHeight)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
            )

            if let pixelSize {
                Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height)) 像素")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
        }
        .task(id: targetURL) {
            guard let url = targetURL else {
                image = nil
                pixelSize = nil
                return
            }
            pixelSize = ThumbnailLoader.pixelDimensions(at: url)
            if let cached = ThumbnailLoader.shared.cached(for: url, maxPixel: 900) {
                image = cached
            } else if SnapshotMode.isActive {
                image = ThumbnailLoader.shared.loadSynchronously(url, maxPixel: 900)
            } else {
                image = await ThumbnailLoader.shared.load(url, maxPixel: 900)
            }
        }
    }
}

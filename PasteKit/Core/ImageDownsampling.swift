//
//  ImageDownsampling.swift
//  PasteKit
//

import CoreGraphics
import ImageIO

/// 用 ImageIO 直接解出缩到 `maxPixel` 的缩略图，避免把 5K 大图整张读进内存。
enum ImageDownsampling {

    static func thumbnail(from source: CGImageSource, maxPixel: CGFloat) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

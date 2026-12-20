//
//  BlobStore.swift
//  PasteKit
//
//  图片内容的落盘与缩略图。原图存 PNG，缩略图存 JPEG（面板只读缩略图，省内存也省 CPU）。
//

import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import AppKit

final class BlobStore {

    let root: URL
    private let blobs: URL
    private let thumbs: URL
    private let rich: URL

    private static let thumbMaxPixel = 420
    /// 缩略图 JPEG 质量：0.74 在体积与清晰度之间取平衡
    private static let thumbQuality = 0.74

    init(root: URL) {
        self.root = root
        self.blobs = root.appendingPathComponent("Blobs", isDirectory: true)
        self.thumbs = root.appendingPathComponent("Thumbs", isDirectory: true)
        self.rich = root.appendingPathComponent("Rich", isDirectory: true)
        let fm = FileManager.default
        for directory in [blobs, thumbs, rich] {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                DebugLog.write("blob: 创建目录失败 \(directory.path): \(error)")
            }
        }
    }

    // MARK: - 写入

    struct StoredImage {
        var file: String
        var thumb: String?
        var byteSize: Int
    }

    /// 把剪贴板里的图片数据落盘。返回 nil 表示数据不可用。
    func storeImage(data: Data, fingerprint: String) -> StoredImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }

        let file = "\(fingerprint).png"
        let fileURL = blobs.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                do {
                    try data.write(to: fileURL, options: .atomic)
                } catch {
                    DebugLog.write("blob: 写入原图失败 \(file): \(error)")
                }
            } else if let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                if !CGImageDestinationFinalize(destination) {
                    DebugLog.write("blob: 转存 PNG 失败 \(file)")
                }
            }
        }

        let thumbName = "\(fingerprint).jpg"
        let thumbURL = thumbs.appendingPathComponent(thumbName)
        var thumbResult: String? = thumbName
        if !FileManager.default.fileExists(atPath: thumbURL.path) {
            if let thumb = Self.makeThumbnail(from: source, maxPixel: Self.thumbMaxPixel),
               let destination = CGImageDestinationCreateWithURL(thumbURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, thumb, [kCGImageDestinationLossyCompressionQuality: Self.thumbQuality] as CFDictionary)
                if !CGImageDestinationFinalize(destination) {
                    thumbResult = nil
                }
            } else {
                thumbResult = nil
            }
        }

        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let bytes = (attributes?[.size] as? Int) ?? data.count
        return StoredImage(file: file, thumb: thumbResult, byteSize: bytes)
    }

    // MARK: - 富文本

    /// 把富文本原始数据（.rtf / .html）落盘，返回文件名。
    /// 用于「保留格式粘贴」：纯文本仍然存在 items.body 里，这里只是额外保留一份原文。
    func storeRichText(data: Data, fingerprint: String, kind: RichTextKind) -> String? {
        let file = "\(fingerprint).\(kind.rawValue)"
        let url = rich.appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: url.path) { return file }
        do {
            try data.write(to: url, options: .atomic)
            return file
        } catch {
            NSLog("PasteKit 保存富文本失败: \(error)")
            return nil
        }
    }

    func richURL(for item: ClipboardItem) -> URL? {
        guard let file = item.richFile else { return nil }
        let url = rich.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func makeThumbnail(from source: CGImageSource, maxPixel: Int) -> CGImage? {
        ImageDownsampling.thumbnail(from: source, maxPixel: CGFloat(maxPixel))
    }

    // MARK: - 读取

    func url(forBlob name: String) -> URL {
        blobs.appendingPathComponent(name)
    }

    func url(forThumb name: String) -> URL {
        thumbs.appendingPathComponent(name)
    }

    /// 缩略图优先，没有就退回原图
    func displayURL(for item: ClipboardItem) -> URL? {
        if let thumb = item.thumbFile {
            let url = thumbs.appendingPathComponent(thumb)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let file = item.imageFile {
            let url = blobs.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    func rawImageURL(for item: ClipboardItem) -> URL? {
        guard let file = item.imageFile else { return nil }
        let url = blobs.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - 清理

    func removeBlobs(for item: ClipboardItem) {
        let fm = FileManager.default
        if let file = item.imageFile { removeItem(at: blobs.appendingPathComponent(file), fm: fm) }
        if let thumb = item.thumbFile { removeItem(at: thumbs.appendingPathComponent(thumb), fm: fm) }
        if let richFile = item.richFile { removeItem(at: rich.appendingPathComponent(richFile), fm: fm) }
    }

    func removeAllBlobs() {
        let fm = FileManager.default
        for directory in [blobs, thumbs, rich] {
            removeItem(at: directory, fm: fm)
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                DebugLog.write("blob: 重建目录失败 \(directory.path): \(error)")
            }
        }
    }

    /// 按文件名删除。文件名带指纹，三个目录都试一遍即可。
    /// 用于「条目刚被删掉，趁还没人再引用就先落盘清理」。
    func removeBlobs(named names: Set<String>) {
        guard !names.isEmpty else { return }
        let fm = FileManager.default
        for directory in [blobs, thumbs, rich] {
            for name in names {
                removeItem(at: directory.appendingPathComponent(name), fm: fm)
            }
        }
    }

    /// 删掉数据库里已经不存在的孤儿文件
    func collectGarbage(referenced: Set<String>) {
        let fm = FileManager.default
        for directory in [blobs, thumbs, rich] {
            guard let files = directoryContents(directory, fm: fm) else { continue }
            for name in files where !referenced.contains(name) {
                removeItem(at: directory.appendingPathComponent(name), fm: fm)
            }
        }
    }

    var totalBytes: Int {
        let fm = FileManager.default
        var total = 0
        for directory in [blobs, thumbs, rich] {
            guard let files = directoryContents(directory, fm: fm) else { continue }
            for name in files {
                let attrs = try? fm.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
                total += (attrs?[.size] as? Int) ?? 0
            }
        }
        return total
    }

    // MARK: - 文件操作

    private func removeItem(at url: URL, fm: FileManager) {
        do {
            try fm.removeItem(at: url)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            // 文件本来就不在：按文件名删时三个目录都会试一遍，属于正常路径
        } catch {
            DebugLog.write("blob: 删除失败 \(url.path): \(error)")
        }
    }

    private func directoryContents(_ directory: URL, fm: FileManager) -> [String]? {
        do {
            return try fm.contentsOfDirectory(atPath: directory.path)
        } catch {
            DebugLog.write("blob: 读取目录失败 \(directory.path): \(error)")
            return nil
        }
    }
}

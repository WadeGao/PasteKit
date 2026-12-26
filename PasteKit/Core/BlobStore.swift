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

final class BlobStore: @unchecked Sendable {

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
        let fm = FileManager.default
        let file = "\(fingerprint).png"
        let thumbName = "\(fingerprint).jpg"
        let fileURL = blobs.appendingPathComponent(file)
        let thumbURL = thumbs.appendingPathComponent(thumbName)

        // 原图与缩略图都在时不必再解码：重复图片、历史数据补录都走这条快路径
        if fm.fileExists(atPath: fileURL.path), fm.fileExists(atPath: thumbURL.path) {
            let attributes = try? fm.attributesOfItem(atPath: fileURL.path)
            let bytes = (attributes?[.size] as? Int) ?? data.count
            return StoredImage(file: file, thumb: thumbName, byteSize: bytes)
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return storeImage(source: source, originalData: data, fingerprint: fingerprint)
    }

    /// 用已经打开的 CGImageSource 落盘：转码与缩略图共用同一个 source，避免重复解码。
    func storeImage(source: CGImageSource, originalData: Data, fingerprint: String) -> StoredImage? {
        let fm = FileManager.default
        let file = "\(fingerprint).png"
        let fileURL = blobs.appendingPathComponent(file)
        if !fm.fileExists(atPath: fileURL.path) {
            if originalData.starts(with: Self.pngMagic) {
                do {
                    try originalData.write(to: fileURL, options: .atomic)
                } catch {
                    DebugLog.write("blob: 写入原图失败 \(file): \(error)")
                }
            } else if let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                // 直接从 source 转码，不把整张大图解成 CGImage 驻留内存
                CGImageDestinationAddImageFromSource(destination, source, 0, nil)
                if !CGImageDestinationFinalize(destination) {
                    DebugLog.write("blob: 转存 PNG 失败 \(file)")
                }
            }
        }

        // 写盘失败（磁盘满 / 无权限）时不要把不存在的文件记进数据库
        guard fm.fileExists(atPath: fileURL.path) else { return nil }

        let thumbName = "\(fingerprint).jpg"
        let thumbURL = thumbs.appendingPathComponent(thumbName)
        var thumbResult: String?
        if fm.fileExists(atPath: thumbURL.path) {
            thumbResult = thumbName
        } else if let thumb = ImageDownsampling.thumbnail(from: source, maxPixel: CGFloat(Self.thumbMaxPixel)),
                  let destination = CGImageDestinationCreateWithURL(thumbURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, thumb, [kCGImageDestinationLossyCompressionQuality: Self.thumbQuality] as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                thumbResult = thumbName
            }
        }

        let attributes = try? fm.attributesOfItem(atPath: fileURL.path)
        let bytes = (attributes?[.size] as? Int) ?? originalData.count
        return StoredImage(file: file, thumb: thumbResult, byteSize: bytes)
    }

    private static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47]

    /// 某个指纹可能落盘的文件名，用于 GC 保护正在写入的 blob
    func blobNames(fingerprint: String, richKind: RichTextKind?) -> Set<String> {
        var names: Set<String> = ["\(fingerprint).png", "\(fingerprint).jpg"]
        if let richKind { names.insert("\(fingerprint).\(richKind.rawValue)") }
        return names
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

    // MARK: - 读取

    func url(forBlob name: String) -> URL {
        blobs.appendingPathComponent(name)
    }

    func url(forThumb name: String) -> URL {
        thumbs.appendingPathComponent(name)
    }

    /// 只拼路径、不访问文件系统。SwiftUI body 里用这个，文件是否存在交给异步加载判断。
    func displayFileURL(for item: ClipboardItem) -> URL? {
        if let thumb = item.thumbFile { return thumbs.appendingPathComponent(thumb) }
        if let file = item.imageFile { return blobs.appendingPathComponent(file) }
        return nil
    }

    func rawImageURL(for item: ClipboardItem) -> URL? {
        guard let file = item.imageFile else { return nil }
        let url = blobs.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 只拼原图路径、不检查存在性
    func rawImageFileURL(for item: ClipboardItem) -> URL? {
        item.imageFile.map { blobs.appendingPathComponent($0) }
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

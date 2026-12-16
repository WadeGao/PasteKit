
//
//  StorageCleanupTests.swift
//  PasteKitTests
//
//  删除条目时磁盘文件是否跟着清理：清空、按条数裁剪、按天数过期、单条删除。
//

import Foundation
import AppKit
import CoreGraphics
import Testing
@testable import PasteKit

@Suite("磁盘清理")
struct StorageCleanupTests {

    /// 画一张小图并编码成 PNG。色调不同，指纹才不同。
    private func imagePayload(tint: CGFloat) throws -> CapturedPayload {
        let side = 40
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: tint, green: 0.4, blue: 1 - tint, alpha: 1))
        context.fill(CGRect(x: 5, y: 5, width: 25, height: 25))
        let image = try #require(context.makeImage())
        let rep = NSBitmapImageRep(cgImage: image)
        let data = try #require(rep.representation(using: .png, properties: [:]))

        return CapturedPayload(
            kind: .image,
            body: "",
            rawBody: nil,
            imagePNG: data,
            sourceApp: "Test",
            sourceBundle: "com.test",
            isSanitized: false,
            fingerprint: Fingerprint.make(kind: .image, body: "", imageData: data)
        )
    }

    private func makeStore() throws -> HistoryStore {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PasteKitCleanup-\(UUID().uuidString)", isDirectory: true)
        return try HistoryStore(directory: directory)
    }

    /// 某个条目的原图 / 缩略图 / 富文本文件是否还在磁盘上
    private func filesExist(for item: ClipboardItem, in store: HistoryStore) -> Bool {
        let fm = FileManager.default
        var urls: [URL] = []
        if let file = item.imageFile { urls.append(store.blobStore.url(forBlob: file)) }
        if let thumb = item.thumbFile { urls.append(store.blobStore.url(forThumb: thumb)) }
        return urls.contains { fm.fileExists(atPath: $0.path) }
    }

    @Test("清空历史（保留置顶）会删掉未置顶条目的图片文件")
    func clearKeepsPinnedFiles() throws {
        let store = try makeStore()
        let kept = try #require(store.insert(try imagePayload(tint: 0.2)))
        let dropped = try #require(store.insert(try imagePayload(tint: 0.8)))
        store.setPinned(kept.id, pinned: true)

        #expect(filesExist(for: kept, in: store))
        #expect(filesExist(for: dropped, in: store))

        store.deleteAll(keepPinned: true)

        #expect(store.count() == 1)
        #expect(filesExist(for: kept, in: store), "置顶条目的图片不该被删")
        #expect(!filesExist(for: dropped, in: store), "被清掉的条目留下了垃圾文件")
    }

    @Test("清空全部历史会把图片目录清空")
    func clearAllRemovesEverything() throws {
        let store = try makeStore()
        _ = try store.insert(imagePayload(tint: 0.3))
        _ = try store.insert(imagePayload(tint: 0.6))

        store.deleteAll(keepPinned: false)

        #expect(store.count() == 0)
        #expect(store.blobStore.totalBytes == 0)
    }

    @Test("超出保留条数被裁剪时，对应文件也删掉")
    func pruneRemovesFiles() throws {
        let store = try makeStore()
        var inserted: [ClipboardItem] = []
        for index in 0..<4 {
            let item = try #require(store.insert(try imagePayload(tint: CGFloat(index) / 4)))
            // 让排序稳定：越晚插入的越新
            Thread.sleep(forTimeInterval: 0.01)
            inserted.append(item)
        }
        let oldest = inserted[0]
        let newest = inserted[3]
        #expect(filesExist(for: oldest, in: store))

        store.prune(limit: 2, retentionDays: 0)

        #expect(store.count() == 2)
        #expect(!filesExist(for: oldest, in: store), "被裁剪的条目留下了垃圾文件")
        #expect(filesExist(for: newest, in: store), "保留的条目文件被误删")
    }

    @Test("按天数过期时，对应文件也删掉")
    func retentionRemovesFiles() throws {
        let store = try makeStore()
        let old = try #require(store.insert(try imagePayload(tint: 0.1)))
        let fresh = try #require(store.insert(try imagePayload(tint: 0.9)))

        // 把旧条目的时间拨到 10 天前
        try store.database.execute("""
        UPDATE items SET updated_at = \(Date().addingTimeInterval(-10 * 86_400).timeIntervalSince1970)
        WHERE id = \(old.id);
        """)

        store.prune(limit: 0, retentionDays: 3)

        #expect(store.count() == 1)
        #expect(!filesExist(for: old, in: store), "过期条目的文件没被删")
        #expect(filesExist(for: fresh, in: store))
    }

    @Test("置顶条目不会被条数裁剪，文件也不会被删")
    func pruneKeepsPinned() throws {
        let store = try makeStore()
        let pinned = try #require(store.insert(try imagePayload(tint: 0.15)))
        store.setPinned(pinned.id, pinned: true)
        for index in 0..<3 {
            _ = try store.insert(try imagePayload(tint: CGFloat(index + 1) / 5))
            Thread.sleep(forTimeInterval: 0.01)
        }

        store.prune(limit: 1, retentionDays: 0)

        #expect(store.item(id: pinned.id) != nil)
        #expect(filesExist(for: pinned, in: store))
    }

    @Test("删除单条会同时删掉它的图片文件")
    func deleteRemovesFiles() throws {
        let store = try makeStore()
        let item = try #require(store.insert(try imagePayload(tint: 0.45)))

        store.delete(id: item.id)

        #expect(!filesExist(for: item, in: store))
        #expect(store.blobStore.totalBytes == 0)
    }

    @Test("清空后 WAL 文件不会一直占着地方")
    func clearTruncatesWAL() throws {
        let store = try makeStore()
        for index in 0..<20 {
            _ = try store.insert(try imagePayload(tint: CGFloat(index) / 20))
        }
        store.deleteAll(keepPinned: false)

        let wal = store.directory.appendingPathComponent("history.sqlite-wal")
        let size = (try? FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? Int) ?? 0
        #expect(size < 200_000, "WAL 没有被截断，实际 \(size) 字节")
    }
}

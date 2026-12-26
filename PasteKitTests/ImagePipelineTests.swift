//
//  ImagePipelineTests.swift
//  PasteKitTests
//
//  图片指纹、去重、后台落盘与剪贴板写回的回归测试。
//

import Foundation
import AppKit
import CoreGraphics
import ImageIO
import Testing
@testable import PasteKit

private func makeBitmap(tint: CGFloat, side: Int = 60) throws -> CGImage {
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
    context.fill(CGRect(x: 8, y: 8, width: side - 16, height: side - 16))
    return try #require(context.makeImage())
}

private func encode(_ image: CGImage, type: String) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func pngData(tint: CGFloat, side: Int = 60) throws -> Data {
    try encode(try makeBitmap(tint: tint, side: side), type: "public.png")
}

private func tiffData(tint: CGFloat, side: Int = 60) throws -> Data {
    try encode(try makeBitmap(tint: tint, side: side), type: "public.tiff")
}

private func imagePayload(data: Data, fingerprint: String? = nil) -> CapturedPayload {
    CapturedPayload(
        kind: .image,
        body: "",
        rawBody: nil,
        imagePNG: data,
        sourceApp: "Test",
        sourceBundle: "com.test",
        isSanitized: false,
        fingerprint: fingerprint ?? Fingerprint.make(kind: .image, body: "", imageData: data)
    )
}

private func makeStore() throws -> HistoryStore {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("PasteKitImage-\(UUID().uuidString)", isDirectory: true)
    return HistoryStore(directory: directory)
}

private final class IDCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    func append(_ id: Int64) {
        lock.lock()
        values.append(id)
        lock.unlock()
    }

    var snapshot: [Int64] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

@Suite("图片管线")
struct ImagePipelineTests {

    @Test("复用 CGImageSource 的指纹与按 Data 计算一致")
    func fingerprintFromSourceMatchesData() throws {
        let data = try pngData(tint: 0.3)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let fromSource = Fingerprint.make(kind: .image, body: "", imageSource: source)
        let fromData = Fingerprint.make(kind: .image, body: "", imageData: data)
        #expect(fromSource == fromData)
    }

    @Test("超过体积上限的图片被拒绝")
    func oversizedImageRejected() {
        #expect(ClipboardMonitor.acceptsImage(data: Data([0x89, 0x50, 0x4E, 0x47])))
        #expect(!ClipboardMonitor.acceptsImage(data: Data()))
        let oversized = Data(count: ClipboardMonitor.maxImageBytes + 1)
        #expect(!ClipboardMonitor.acceptsImage(data: oversized))
        let atLimit = Data(count: ClipboardMonitor.maxImageBytes)
        #expect(ClipboardMonitor.acceptsImage(data: atLimit))
    }

    @Test("重复图片先查重，不再解码也不重写文件")
    func duplicateSkipsDecode() throws {
        let store = try makeStore()
        let png = try pngData(tint: 0.4)
        let first = try #require(store.insert(imagePayload(data: png)))

        // 同一个指纹，但图片数据已经不可解码：先查重就不该失败
        let duplicate = CapturedPayload(
            kind: .image,
            body: "",
            rawBody: nil,
            imagePNG: Data("not an image".utf8),
            sourceApp: "Other",
            sourceBundle: "com.other",
            isSanitized: false,
            fingerprint: first.fingerprint
        )
        let again = try #require(store.insert(duplicate))
        #expect(again.id == first.id)
        #expect(store.count() == 1)
        #expect(again.sourceApp == "Other")
    }

    @Test("同一张图换容器格式仍命中同一条，原图文件不被改写")
    func tiffDuplicateKeepsPNG() throws {
        let store = try makeStore()
        let png = try pngData(tint: 0.55)
        let tiff = try tiffData(tint: 0.55)
        let first = try #require(store.insert(imagePayload(data: png)))
        let blobURL = try #require(first.imageFile.map { store.blobStore.url(forBlob: $0) })
        let before = try Data(contentsOf: blobURL)

        let again = try #require(store.insert(imagePayload(data: tiff)))
        #expect(again.id == first.id)
        #expect(store.count() == 1)
        #expect(try Data(contentsOf: blobURL) == before)
    }

    @Test("并发插入同一张图只产生一行")
    func concurrentDuplicateInsert() throws {
        let store = try makeStore()
        let png = try pngData(tint: 0.7)
        let payload = imagePayload(data: png)
        let ids = IDCollector()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if let item = store.insert(payload) {
                ids.append(item.id)
            }
        }
        #expect(store.count() == 1)
        #expect(ids.snapshot.count == 8)
        #expect(Set(ids.snapshot).count == 1)
    }

    @Test("insertImage 在后台一次算指纹并落盘")
    func insertImageComputesFingerprint() throws {
        let store = try makeStore()
        let tiff = try tiffData(tint: 0.25)
        let item = try #require(store.insertImage(imagePayload(data: tiff, fingerprint: "")))
        #expect(item.fingerprint == Fingerprint.make(kind: .image, body: "", imageData: tiff))

        let blobURL = try #require(item.imageFile.map { store.blobStore.url(forBlob: $0) })
        let bytes = try Data(contentsOf: blobURL)
        #expect(bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        let thumbURL = try #require(item.thumbFile.map { store.blobStore.url(forThumb: $0) })
        #expect(FileManager.default.fileExists(atPath: thumbURL.path))
    }

    @Test("图片写回时按需生成可解码的 TIFF")
    func tiffDataFromPNG() throws {
        let png = try pngData(tint: 0.9, side: 32)
        let tiff = try #require(PasteboardWriter.tiffData(fromPNG: png))
        let source = try #require(CGImageSourceCreateWithData(tiff as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((props[kCGImagePropertyPixelWidth] as? Int) == 32)
        #expect((props[kCGImagePropertyPixelHeight] as? Int) == 32)
    }

    @Test("剪贴板图片项按需提供 PNG 与 TIFF，并保持 provider 存活")
    func imagePasteboardItemProvider() throws {
        let png = try pngData(tint: 0.6, side: 24)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        let item = PasteboardWriter.makeImagePasteboardItem(pngData: png)
        #expect(pasteboard.writeObjects([item]))
        #expect(pasteboard.data(forType: .png) == png)
        let tiff = try #require(pasteboard.data(forType: .tiff))
        let source = try #require(CGImageSourceCreateWithData(tiff as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
    }

    @Test("图片写回走按需 provider，文件缺失时不破坏原剪贴板")
    func writeImageUsesProviderAndKeepsClipboardOnFailure() throws {
        let store = try makeStore()
        let png = try pngData(tint: 0.35, side: 24)
        let stored = try #require(store.insert(imagePayload(data: png)))

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(PasteboardWriter.write(stored, store: store, pasteboard: pasteboard))
        #expect(pasteboard.data(forType: .png) == png)
        #expect(pasteboard.data(forType: .tiff) != nil)

        // 原图已被删掉的条目：写回失败，但剪贴板里原有内容要保留
        pasteboard.clearContents()
        pasteboard.setString("keep me", forType: .string)
        store.delete(id: stored.id)
        #expect(!PasteboardWriter.write(stored, store: store, pasteboard: pasteboard))
        #expect(pasteboard.string(forType: .string) == "keep me")
    }
}

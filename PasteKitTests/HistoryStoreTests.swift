//
//  HistoryStoreTests.swift
//  PasteKitTests
//
//  存储层与内容模型的单元测试。
//

import Foundation
import AppKit
import CoreGraphics
import Carbon.HIToolbox
import Testing
@testable import PasteKit

private func makeStore() throws -> HistoryStore {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("PasteKitTests-\(UUID().uuidString)", isDirectory: true)
    return try HistoryStore(directory: directory)
}

private func textPayload(
    _ text: String,
    kind: ClipboardKind = .text,
    sourceApp: String = "Test",
    sourceBundle: String = "com.test"
) -> CapturedPayload {
    CapturedPayload(
        kind: kind,
        body: text,
        rawBody: nil,
        imagePNG: nil,
        sourceApp: sourceApp,
        sourceBundle: sourceBundle,
        isSanitized: false,
        fingerprint: Fingerprint.make(kind: kind, body: text, imageData: nil)
    )
}

/// 画一张小图并编码成 PNG。每张图色调不同，指纹才不同。
private func pngData(tint: CGFloat) throws -> Data {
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
    return try #require(rep.representation(using: .png, properties: [:]))
}

private func imagePayload(tint: CGFloat) throws -> CapturedPayload {
    let data = try pngData(tint: tint)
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

@Suite("历史存储")
struct HistoryStoreTests {

    @Test("写入后能读回")
    func insertAndRead() throws {
        let store = try makeStore()
        let item = try #require(store.insert(textPayload("hello world")))
        #expect(item.id > 0)
        #expect(item.body == "hello world")
        #expect(store.count() == 1)

        let recent = store.recent()
        #expect(recent.count == 1)
        #expect(recent.first?.body == "hello world")
        #expect(recent.first?.sourceApp == "Test")
    }

    @Test("相同内容不会重复入库，只会被顶到最前面")
    func deduplication() throws {
        let store = try makeStore()
        let first = try #require(store.insert(textPayload("重复的内容")))
        _ = store.insert(textPayload("另一条"))
        let again = try #require(store.insert(textPayload("重复的内容")))

        #expect(store.count() == 2)
        #expect(again.id == first.id)
        #expect(store.recent().first?.id == first.id)
    }

    @Test("重复复制会刷新来源应用与时间，列表里看起来就是刚复制的那条")
    func duplicateRefreshesSourceAndTime() throws {
        let store = try makeStore()
        let first = try #require(store.insert(textPayload("同一段内容", sourceApp: "Safari", sourceBundle: "com.apple.Safari")))
        _ = store.insert(textPayload("插在中间的一条"))

        // 隔一会儿再从另一个应用复制同样的内容
        Thread.sleep(forTimeInterval: 0.02)
        let again = try #require(store.insert(textPayload("同一段内容", sourceApp: "Xcode", sourceBundle: "com.apple.dt.Xcode")))

        #expect(store.count() == 2)
        #expect(again.id == first.id)
        #expect(again.sourceApp == "Xcode")
        #expect(again.sourceBundle == "com.apple.dt.Xcode")
        #expect(again.updatedAt > first.updatedAt)
        #expect(store.recent().first?.id == first.id)
    }

    @Test("重复复制不会把置顶状态改掉")
    func duplicateKeepsPin() throws {
        let store = try makeStore()
        let first = try #require(store.insert(textPayload("钉住的内容")))
        store.setPinned(first.id, pinned: true)
        _ = store.insert(textPayload("别的"))

        _ = store.insert(textPayload("钉住的内容", sourceApp: "Xcode"))

        #expect(store.item(id: first.id)?.isPinned == true)
    }

    @Test("同一张图换个容器格式复制，仍算同一张图")
    func imageFingerprintIgnoresContainer() throws {
        // 画一张 80×80 的图，分别编码成 PNG 与 TIFF
        let side = 80
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 10, y: 10, width: 40, height: 40))
        let image = try #require(context.makeImage())

        let rep = NSBitmapImageRep(cgImage: image)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let tiff = try #require(rep.representation(using: .tiff, properties: [:]))
        #expect(png != tiff)

        let a = Fingerprint.make(kind: .image, body: "", imageData: png)
        let b = Fingerprint.make(kind: .image, body: "", imageData: tiff)
        #expect(a == b)
    }

    @Test("不同的图片指纹不同")
    func imageFingerprintDiffers() throws {
        func image(filled: Bool) throws -> Data {
            let side = 60
            let context = try #require(CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(gray: 0.9, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            if filled {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(CGRect(x: 5, y: 5, width: 30, height: 30))
            }
            let cg = try #require(context.makeImage())
            return try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        }

        let a = Fingerprint.make(kind: .image, body: "", imageData: try image(filled: true))
        let b = Fingerprint.make(kind: .image, body: "", imageData: try image(filled: false))
        #expect(a != b)
    }

    @Test("搜索按内容过滤，忽略大小写")
    func search() throws {
        let store = try makeStore()
        _ = store.insert(textPayload("Hello SwiftUI"))
        _ = store.insert(textPayload("goodbye appkit"))

        #expect(store.search("swiftui", kind: nil).count == 1)
        #expect(store.search("APPKIT", kind: nil).count == 1)
        #expect(store.search("nothing", kind: nil).isEmpty)
    }

    @Test("按类型筛选")
    func filterByKind() throws {
        let store = try makeStore()
        _ = store.insert(textPayload("纯文本"))
        _ = store.insert(textPayload("https://example.com/a", kind: .link))

        #expect(store.search("", kind: .link).count == 1)
        #expect(store.search("", kind: .text).count == 1)
        #expect(store.count(kind: .image) == 0)
    }

    @Test("置顶项排在前面，且不会被裁剪")
    func pinningAndPrune() throws {
        let store = try makeStore()
        let old = try #require(store.insert(textPayload("最旧的一条")))
        store.setPinned(old.id, pinned: true)
        for index in 0..<5 {
            _ = store.insert(textPayload("内容 \(index)"))
        }
        store.prune(limit: 2, retentionDays: 0)

        let items = store.recent()
        #expect(items.contains { $0.id == old.id })
        #expect(items.first?.isPinned == true)
        #expect(items.filter { !$0.isPinned }.count == 2)
    }

    @Test("删除单条")
    func deletion() throws {
        let store = try makeStore()
        let item = try #require(store.insert(textPayload("待删除")))
        store.delete(id: item.id)
        #expect(store.count() == 0)
        #expect(store.item(id: item.id) == nil)
    }

    @Test("清空时保留置顶")
    func clearKeepingPinned() throws {
        let store = try makeStore()
        let pinned = try #require(store.insert(textPayload("置顶的")))
        store.setPinned(pinned.id, pinned: true)
        _ = store.insert(textPayload("普通的"))

        store.deleteAll(keepPinned: true)
        #expect(store.count() == 1)
        #expect(store.recent().first?.body == "置顶的")
    }

    @Test("touch 会更新使用时间并累加使用次数")
    func touchUpdatesUsage() throws {
        let store = try makeStore()
        let item = try #require(store.insert(textPayload("会被再次使用")))
        store.touch(id: item.id)
        store.touch(id: item.id)
        let updated = try #require(store.item(id: item.id))
        #expect(updated.useCount == 2)
    }
}

@Suite("内容模型")
struct ClipboardItemTests {

    private func makeItem(kind: ClipboardKind, body: String) -> ClipboardItem {
        ClipboardItem(kind: kind, body: body)
    }

    @Test("多行文本只取第一行作为标题")
    func firstLineTitle() {
        let item = makeItem(kind: .text, body: "\n\n第一行内容\n第二行\n第三行")
        #expect(item.firstLineText == "第一行内容")
        #expect(item.lineCount == 3)
        #expect(item.displayTitle == "第一行内容")
        #expect(item.detailText == "3 行")
    }

    @Test("单行文本显示字符数")
    func singleLineDetail() {
        let item = makeItem(kind: .text, body: "12345")
        #expect(item.detailText == "5 字符")
    }

    @Test("链接拆成域名和路径，去掉 www.")
    func linkParts() {
        let item = makeItem(kind: .link, body: "https://www.example.com/a/b?x=1")
        let parts = item.linkParts
        #expect(parts?.host == "example.com")
        #expect(parts?.rest.hasPrefix("/a/b") == true)
        #expect(item.host == "www.example.com")
    }

    @Test("文件取末级名称")
    func fileTitle() {
        let item = makeItem(kind: .file, body: "file:///Users/wade/Documents/note.md\nfile:///tmp/b.txt")
        #expect(item.displayTitle == "note.md")
        #expect(item.detailText == "2 个文件")
    }

    @Test("指纹相同则内容相同")
    func fingerprintStability() {
        let a = Fingerprint.make(kind: .text, body: "abc", imageData: nil)
        let b = Fingerprint.make(kind: .text, body: "abc", imageData: nil)
        let c = Fingerprint.make(kind: .text, body: "abd", imageData: nil)
        #expect(a == b)
        #expect(a != c)
        #expect(a.count == 64)
    }
}

@Suite("快捷键")
struct KeyComboTests {

    @Test("修饰键转换成 Carbon 位")
    func carbonModifiers() {
        let combo = KeyCombo(keyCode: 9, rawModifiers: UInt(NSEvent.ModifierFlags([.command, .shift]).rawValue))
        #expect(combo.carbonModifiers & UInt32(cmdKey) != 0)
        #expect(combo.carbonModifiers & UInt32(shiftKey) != 0)
        #expect(combo.carbonModifiers & UInt32(optionKey) == 0)
    }

    @Test("展示字符串包含修饰符与按键")
    func displayString() {
        let combo = KeyCombo(keyCode: 9, rawModifiers: UInt(NSEvent.ModifierFlags([.command, .shift]).rawValue))
        #expect(combo.displayString == "⇧⌘V")
        #expect(combo.glyphs == ["⇧", "⌘", "V"])
    }

    @Test("持久化往返")
    func persistence() {
        let defaults = UserDefaults(suiteName: "KeyComboTests")!
        defaults.removePersistentDomain(forName: "KeyComboTests")
        let combo = KeyCombo(keyCode: 40, rawModifiers: UInt(NSEvent.ModifierFlags([.option]).rawValue))
        KeyCombo.save(combo, key: "test", to: defaults)
        #expect(KeyCombo.load(key: "test", from: defaults) == combo)
    }
}

@Suite("内置规则文件")
struct BuiltinRulesTests {

    @Test("规则来自 JSON 资源，内容完整")
    func rulesLoaded() {
        #expect(BuiltinRules.source != .fallback)
        #expect(BuiltinRules.sites.count >= 25)
        #expect(BuiltinRules.globalParams.count >= 100)
        #expect(BuiltinRules.redirects.count >= 10)
        #expect(BuiltinRules.version >= 1)
        #expect(!BuiltinRules.updatedAt.isEmpty)
    }

    @Test("站点命中返回 siteID，供单独关闭使用")
    func siteMatching() {
        let hit = BuiltinRules.match(host: "www.amazon.co.uk")
        #expect(hit?.siteID == "amazon")
        #expect(hit?.domain == "amazon.co.uk")
        #expect(hit?.displayName == "Amazon")
        #expect(BuiltinRules.match(host: "example.com") == nil)
    }

    @Test("关掉某个站点后，该站点不再被消毒，其它站点不受影响")
    func disablingSite() {
        let url = "https://www.amazon.com/dp/B08N5WRWNW?tag=aff-20&th=1"

        var rules = SanitizerRules.default
        #expect(URLSanitizer.sanitize(url, rules: rules)?.sanitized.contains("tag=") == false)

        rules.disabledBuiltinSites = ["amazon"]
        let disabled = URLSanitizer.sanitize(url, rules: rules)
        #expect(disabled?.sanitized.contains("tag=aff-20") == true)

        // 别的站点仍然生效
        let bili = URLSanitizer.sanitize(
            "https://www.bilibili.com/video/BV1xx?vd_source=abc",
            rules: rules
        )
        #expect(bili?.sanitized.contains("vd_source") == false)
    }

    @Test("关掉全局分组后只剩站点规则")
    func disablingGlobalScope() {
        var rules = SanitizerRules.default
        rules.disabledBuiltinSites = [BuiltinRules.globalScopeID]
        let result = URLSanitizer.sanitize(
            "https://example.com/a?utm_source=x&id=1",
            rules: rules
        )
        #expect(result?.sanitized.contains("utm_source=x") == true)
    }

    @Test("关掉跳转还原后不再展开中转链接")
    func disablingRedirects() {
        let url = "https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2Fa"
        var rules = SanitizerRules.default
        #expect(URLSanitizer.sanitize(url, rules: rules)?.sanitized.contains("l.facebook.com") == false)

        rules.disabledBuiltinSites = [BuiltinRules.redirectScopeID]
        let kept = URLSanitizer.sanitize(url, rules: rules)
        #expect(kept?.sanitized.contains("l.facebook.com") == true)
    }

    @Test("规则文件可以编码再解码，字段不丢")
    func documentRoundTrip() throws {
        let data = try JSONEncoder().encode(BuiltinRules.document)
        let decoded = try JSONDecoder().decode(BuiltinRuleDocument.self, from: data)
        #expect(decoded.sites.count == BuiltinRules.sites.count)
        #expect(decoded.globalParams.count == BuiltinRules.document.globalParams.count)
        #expect(decoded.redirects.count == BuiltinRules.redirects.count)
    }
}

@Suite("链接消毒接入")
struct SanitizerIntegrationTests {

    @Test("复制链接时按规则清理")
    func sanitizeOnCapture() throws {
        let result = try #require(URLSanitizer.sanitize(
            "https://example.com/article?utm_source=wechat&id=42&fbclid=abc",
            rules: SanitizerRules.default
        ))
        #expect(result.changed == true)
        #expect(result.sanitized.contains("utm_source") == false)
        #expect(result.sanitized.contains("fbclid") == false)
        #expect(result.sanitized.contains("id=42") == true)
    }

    @Test("关闭开关后保持原样")
    func disabledRulesDoNothing() throws {
        var rules = SanitizerRules.default
        rules.enabled = false
        let result = try #require(URLSanitizer.sanitize("https://example.com/a?utm_source=x", rules: rules))
        #expect(result.changed == false)
        #expect(result.sanitized.contains("utm_source") == true)
    }

    @Test("普通文字不会被当成链接")
    func plainTextIsNotURL() {
        #expect(URLSanitizer.looksLikeURL("今天下午三点开会") == false)
        #expect(URLSanitizer.looksLikeURL("https://example.com/a?b=1") == true)
    }
}

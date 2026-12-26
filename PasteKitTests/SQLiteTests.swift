//
//  SQLiteTests.swift
//  PasteKitTests
//
//  单锁、预编译语句缓存与初始化兜底。
//

import Foundation
import Testing
@testable import PasteKit

private func textPayload(_ text: String, kind: ClipboardKind = .text) -> CapturedPayload {
    CapturedPayload(
        kind: kind,
        body: text,
        rawBody: nil,
        imagePNG: nil,
        sourceApp: "Test",
        sourceBundle: "com.test",
        isSanitized: false,
        fingerprint: Fingerprint.make(kind: kind, body: text, imageData: nil)
    )
}

@Suite("SQLite 封装")
struct SQLiteTests {

    @Test("数据目录不可用时回退到内存库，读写仍然可用")
    func unwritableDirectoryFallsBackToMemory() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PasteKitBadDir-\(UUID().uuidString)", isDirectory: true)
        // 用普通文件占住目录路径，让建目录与打开数据库都失败
        try Data("not a directory".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = HistoryStore(directory: root)
        let item = try #require(store.insert(textPayload("内存里的记录")))
        #expect(item.body == "内存里的记录")
        #expect(store.recent().count == 1)
        #expect(store.count() == 1)
    }

    @Test("并发读写与插入不崩溃、不丢数据")
    func concurrentReadWrite() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PasteKitConcurrent-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(directory: directory)

        DispatchQueue.concurrentPerform(iterations: 40) { index in
            if index.isMultiple(of: 2) {
                _ = store.insert(textPayload("并发内容 \(index)"))
            } else {
                _ = store.recent(limit: 50)
                _ = store.count()
            }
        }

        #expect(store.count() == 20)
        #expect(store.recent(limit: 50).count == 20)
    }

    @Test("预编译语句缓存会在多次查询间正确重置绑定")
    func statementCacheResetsBindings() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PasteKitStmt-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(directory: directory)

        let text = try #require(store.insert(textPayload("alpha text", kind: .text)))
        let link = try #require(store.insert(textPayload("https://alpha.example.com", kind: .link)))

        #expect(store.search("alpha", kind: nil).count == 2)
        #expect(store.search("alpha", kind: .link).map(\.id) == [link.id])
        #expect(store.search("alpha", kind: .text).map(\.id) == [text.id])
        #expect(store.search("", kind: .link).map(\.id) == [link.id])

        store.setPinned(text.id, pinned: true)
        #expect(store.item(id: text.id)?.isPinned == true)
        store.setPinned(text.id, pinned: false)
        #expect(store.item(id: text.id)?.isPinned == false)

        let snippet = try #require(store.saveSnippet(Snippet(title: "旧标题", body: "正文")))
        var edited = snippet
        edited.title = "新标题"
        edited.body = "新正文"
        _ = store.saveSnippet(edited)
        #expect(store.snippets().first?.title == "新标题")
        #expect(store.snippets().first?.body == "新正文")

        store.setOCRText("识别文字", for: text.id)
        #expect(store.item(id: text.id)?.ocrText == "识别文字")
        store.setOCRText(nil, for: text.id)
        #expect(store.item(id: text.id)?.ocrText == nil)
    }
}

//
//  HistoryModelTests.swift
//  PasteKitTests
//
//  面板派生数据缓存、增量更新与 OCR 状态。
//

import Foundation
import Testing
@testable import PasteKit

@MainActor
private func makeModel() -> (HistoryModel, HistoryStore) {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("PasteKitModel-\(UUID().uuidString)", isDirectory: true)
    let store = HistoryStore(directory: directory)
    return (HistoryModel(store: store), store)
}

private func payload(_ text: String, kind: ClipboardKind = .text) -> CapturedPayload {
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

@Suite("历史模型")
@MainActor
struct HistoryModelTests {

    @Test("筛选与搜索结果随 filter / query 更新")
    func filteredUpdates() throws {
        let (model, store) = makeModel()
        let text = try #require(store.insert(payload("Hello SwiftUI")))
        let link = try #require(store.insert(payload("https://swiftui.example.com/a", kind: .link)))
        let other = try #require(store.insert(payload("会议纪要\n第二行")))
        model.reload()

        #expect(model.filtered.count == 3)

        model.filter = .text
        #expect(Set(model.filtered.map(\.id)) == [text.id, other.id])

        model.query = "swiftui"
        #expect(model.filtered.map(\.id) == [text.id])

        model.filter = .link
        #expect(model.filtered.map(\.id) == [link.id])

        model.query = ""
        model.filter = .all
        #expect(model.filtered.count == 3)
    }

    @Test("selectedItem 只在选中项属于当前筛选结果时返回")
    func selectedItemFollowsFilter() throws {
        let (model, store) = makeModel()
        let text = try #require(store.insert(payload("纯文本")))
        let link = try #require(store.insert(payload("https://example.com/x", kind: .link)))
        model.reload()

        model.selectedID = text.id
        #expect(model.selectedItem?.id == text.id)

        model.filter = .link
        #expect(model.selectedItem == nil)

        model.select(index: 0)
        #expect(model.selectedID == link.id)
        #expect(model.selectedItem?.id == link.id)
    }

    @Test("片段标签筛选、搜索与标签计数")
    func snippetsDerivedData() throws {
        let (model, store) = makeModel()
        _ = store.saveSnippet(Snippet(title: "邮箱", body: "a@b.com", group: "常用", tags: ["工作", "常用"]))
        _ = store.saveSnippet(Snippet(title: "SQL", body: "SELECT 1", group: "开发", tags: ["工作"]))
        _ = store.saveSnippet(Snippet(title: "地址", body: "上海市", group: "常用", tags: ["生活"]))
        model.reload()

        #expect(model.filteredSnippets.count == 3)
        #expect(model.tagCounts.first?.tag == "工作")
        #expect(model.tagCounts.first?.count == 2)
        #expect(model.allTags.contains("常用"))

        model.selectedTag = "工作"
        #expect(model.filteredSnippets.count == 2)

        model.query = "sql"
        #expect(model.filteredSnippets.map(\.title) == ["SQL"])

        model.selectedTag = nil
        model.query = "生活"
        #expect(model.filteredSnippets.map(\.title) == ["地址"])
    }

    @Test("删除条目后列表与选择原地更新")
    func deleteIncremental() throws {
        let (model, store) = makeModel()
        let first = try #require(store.insert(payload("第一条")))
        let second = try #require(store.insert(payload("第二条")))
        model.reload()
        model.selectedID = first.id

        model.delete(first)

        #expect(model.items.map(\.id) == [second.id])
        #expect(model.filtered.map(\.id) == [second.id])
        #expect(model.selectedID == second.id)
        #expect(store.count() == 1)
    }

    @Test("置顶后原地重排，数据库同步")
    func togglePinReorders() throws {
        let (model, store) = makeModel()
        let first = try #require(store.insert(payload("旧的一条")))
        Thread.sleep(forTimeInterval: 0.01)
        let second = try #require(store.insert(payload("新的一条")))
        model.reload()
        #expect(model.items.map(\.id) == [second.id, first.id])

        model.togglePin(first)

        #expect(model.items.first?.id == first.id)
        #expect(model.items.first?.isPinned == true)
        #expect(model.selectedID == first.id)
        #expect(store.item(id: first.id)?.isPinned == true)
    }

    @Test("新捕获条目增量插入与重复顶置")
    func applyCapturedIncremental() throws {
        let (model, store) = makeModel()
        let pinned = try #require(store.insert(payload("置顶的")))
        store.setPinned(pinned.id, pinned: true)
        let normal = try #require(store.insert(payload("普通")))
        model.reload()

        // 新条目插到未置顶区最前面
        let fresh = try #require(store.insert(payload("新来的")))
        model.applyCaptured(fresh)
        #expect(model.items.map(\.id) == [pinned.id, fresh.id, normal.id])

        // 重复内容顶到最前面并刷新来源
        var dup = payload("普通", kind: .text)
        dup.sourceApp = "Safari"
        let bumped = try #require(store.insert(dup))
        model.applyCaptured(bumped)
        #expect(model.items.map(\.id) == [pinned.id, bumped.id, fresh.id])
        #expect(model.items.first(where: { $0.id == bumped.id })?.sourceApp == "Safari")
    }

    @Test("OCR 进行中状态与文字回填")
    func ocrPendingAndApply() throws {
        let (model, store) = makeModel()
        let item = try #require(store.insert(payload("图片条目")))
        model.reload()

        model.beginOCR(itemID: item.id)
        #expect(model.ocrPendingIDs.contains(item.id))
        #expect(model.ocrInProgress == 1)

        model.finishOCR(itemID: item.id, text: "识别出的文字")
        #expect(model.ocrInProgress == 0)
        #expect(!model.ocrPendingIDs.contains(item.id))
        #expect(model.items.first?.ocrText == "识别出的文字")

        model.query = "识别出"
        #expect(model.filtered.map(\.id) == [item.id])
    }
}

//
//  HistoryModel.swift
//  PasteKit
//
//  面板的数据与选择状态。历史常驻内存（默认 600 条，约 100KB），
//  所以打开面板是零查询、零等待的。
//

import Foundation
import AppKit

enum HistoryFilter: Int, CaseIterable, Identifiable {
    case all, text, link, image, file

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .text: "文本"
        case .link: "链接"
        case .image: "图片"
        case .file: "文件"
        }
    }

    var kind: ClipboardKind? {
        switch self {
        case .all: nil
        case .text: .text
        case .link: .link
        case .image: .image
        case .file: .file
        }
    }
}

@MainActor
@Observable
final class HistoryModel {

    private(set) var items: [ClipboardItem] = []

    var query: String = ""
    var filter: HistoryFilter = .all
    var selectedID: Int64?
    var isVisible: Bool = false

    /// 数据源
    weak var store: HistoryStore?

    init(store: HistoryStore?) {
        self.store = store
        reload()
    }

    // MARK: - 派生数据

    var filtered: [ClipboardItem] {
        var result = items
        if let kind = filter.kind {
            result = result.filter { $0.kind == kind }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result = result.filter { item in
                if item.body.range(of: trimmed, options: .caseInsensitive) != nil { return true }
                if let app = item.sourceApp, app.range(of: trimmed, options: .caseInsensitive) != nil { return true }
                return false
            }
        }
        return result
    }

    var selectedItem: ClipboardItem? {
        guard let selectedID else { return nil }
        return filtered.first { $0.id == selectedID }
    }

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return filtered.firstIndex { $0.id == selectedID }
    }

    func count(for filter: HistoryFilter) -> Int {
        guard let kind = filter.kind else { return items.count }
        return items.lazy.filter { $0.kind == kind }.count
    }

    // MARK: - 数据

    func reload() {
        guard let store else { return }
        items = store.recent(limit: max(200, Preferences.shared.historyLimit))
    }

    func prepareForDisplay() {
        query = ""
        filter = .all
        reload()
        selectedID = filtered.first?.id
    }

    // MARK: - 选择

    func moveSelection(by delta: Int) {
        let list = filtered
        guard !list.isEmpty else { selectedID = nil; return }
        guard let current = list.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = list.first?.id
            return
        }
        let next = min(max(current + delta, 0), list.count - 1)
        selectedID = list[next].id
    }

    func select(index: Int) {
        let list = filtered
        guard list.indices.contains(index) else { return }
        selectedID = list[index].id
    }

    func select(id: Int64) {
        selectedID = id
    }

    // MARK: - 修改

    func delete(_ item: ClipboardItem) {
        guard let store else { return }
        let index = filtered.firstIndex { $0.id == item.id }
        store.delete(id: item.id)
        reload()
        // 删完后把选择落到相邻一条
        let list = filtered
        if list.isEmpty {
            selectedID = nil
        } else if let index {
            let next = min(index, list.count - 1)
            selectedID = list[next].id
        } else {
            selectedID = list.first?.id
        }
    }

    func togglePin(_ item: ClipboardItem) {
        guard let store else { return }
        store.setPinned(item.id, pinned: !item.isPinned)
        reload()
        selectedID = item.id
    }

    func clearAll(keepPinned: Bool) {
        guard let store else { return }
        store.deleteAll(keepPinned: keepPinned)
        reload()
        selectedID = filtered.first?.id
    }
}

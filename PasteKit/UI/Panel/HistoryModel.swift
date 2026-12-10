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
    case all, text, link, image, file, snippets

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .text: "文本"
        case .link: "链接"
        case .image: "图片"
        case .file: "文件"
        case .snippets: "片段"
        }
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .snippets: "bookmark"
        }
    }

    var isSnippets: Bool { self == .snippets }

    var kind: ClipboardKind? {
        switch self {
        case .all, .snippets: nil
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
    private(set) var snippets: [Snippet] = []

    var query: String = ""
    var filter: HistoryFilter = .all
    var selectedID: Int64?
    var selectedSnippetID: Int64?
    /// 片段模式下的标签筛选；nil 表示全部
    var selectedTag: String?
    var isVisible: Bool = false

    /// 正在后台做 OCR 的条目数，用于面板底部提示
    var ocrInProgress: Int = 0

    /// 是否已获得辅助功能权限（决定 ⏎ 是真粘贴还是只复制到剪贴板）
    var canAutoPaste: Bool = true

    /// 刚刚因为缺少权限而没能自动粘贴，面板顶部要说明一句
    var showsPastePermissionNotice: Bool = false

    /// 数据源
    weak var store: HistoryStore?

    init(store: HistoryStore?) {
        self.store = store
        reload()
    }

    // MARK: - 派生数据

    var isSnippetsMode: Bool { filter.isSnippets }

    var filtered: [ClipboardItem] {
        var result = items
        if let kind = filter.kind {
            result = result.filter { $0.kind == kind }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            // 正文、来源应用、OCR 文字都参与匹配
            result = result.filter { item in
                item.searchableText.range(of: trimmed, options: .caseInsensitive) != nil
            }
        }
        return result
    }

    var filteredSnippets: [Snippet] {
        var result = snippets
        if let selectedTag {
            result = result.filter { $0.hasTag(selectedTag) }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return result }
        return result.filter { snippet in
            snippet.title.range(of: trimmed, options: .caseInsensitive) != nil
                || snippet.body.range(of: trimmed, options: .caseInsensitive) != nil
                || snippet.group.range(of: trimmed, options: .caseInsensitive) != nil
                || snippet.tags.contains { $0.range(of: trimmed, options: .caseInsensitive) != nil }
        }
    }

    /// 所有标签及出现次数，按次数降序、同次数按字母序
    var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: (display: String, count: Int)] = [:]
        for snippet in snippets {
            for tag in snippet.normalizedTags {
                let key = tag.lowercased()
                if var existing = counts[key] {
                    existing.count += 1
                    counts[key] = existing
                } else {
                    counts[key] = (tag, 1)
                }
            }
        }
        return counts.values
            .map { (tag: $0.display, count: $0.count) }
            .sorted { lhs, rhs in
                lhs.count == rhs.count
                    ? lhs.tag.localizedStandardCompare(rhs.tag) == .orderedAscending
                    : lhs.count > rhs.count
            }
    }

    /// 全局标签池：按使用次数排序，供输入联想与重命名合并使用
    var allTags: [String] { tagCounts.map(\.tag) }

    /// 标签是否已在标签池里（忽略大小写）
    func existingTag(matching name: String) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !key.isEmpty else { return nil }
        return allTags.first { $0.lowercased() == key }
    }

    var selectedItem: ClipboardItem? {
        guard let selectedID else { return nil }
        return filtered.first { $0.id == selectedID }
    }

    var selectedSnippet: Snippet? {
        guard let selectedSnippetID else { return nil }
        return filteredSnippets.first { $0.id == selectedSnippetID }
    }

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return filtered.firstIndex { $0.id == selectedID }
    }

    func count(for filter: HistoryFilter) -> Int {
        if filter.isSnippets { return snippets.count }
        guard let kind = filter.kind else { return items.count }
        return items.lazy.filter { $0.kind == kind }.count
    }

    // MARK: - 数据

    func reload() {
        guard let store else { return }
        items = store.recent(limit: max(200, Preferences.shared.historyLimit))
        snippets = store.snippets()
    }

    func prepareForDisplay() {
        query = ""
        filter = .all
        selectedTag = nil
        reload()
        selectedID = filtered.first?.id
        selectedSnippetID = nil
        // 权限可能是在设置里刚授予的，每次打开面板都重新问一次
        canAutoPaste = AccessibilityService.isTrusted
        showsPastePermissionNotice = false
    }

    /// 只刷新片段列表（编辑后调用，避免整表重载）
    func reloadSnippets() {
        guard let store else { return }
        snippets = store.snippets()
    }

    // MARK: - 选择

    func moveSelection(by delta: Int) {
        if isSnippetsMode {
            let list = filteredSnippets
            guard !list.isEmpty else { selectedSnippetID = nil; return }
            guard let current = list.firstIndex(where: { $0.id == selectedSnippetID }) else {
                selectedSnippetID = list.first?.id
                return
            }
            let next = min(max(current + delta, 0), list.count - 1)
            selectedSnippetID = list[next].id
            return
        }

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
        if isSnippetsMode {
            let list = filteredSnippets
            guard list.indices.contains(index) else { return }
            selectedSnippetID = list[index].id
            return
        }
        let list = filtered
        guard list.indices.contains(index) else { return }
        selectedID = list[index].id
    }

    func select(id: Int64) {
        selectedID = id
    }

    func selectSnippet(id: Int64) {
        selectedSnippetID = id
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

    // MARK: - 片段

    /// 新建一个空片段并选中它，方便直接在右侧编辑。
    @discardableResult
    func createSnippet() -> Snippet? {
        guard let store else { return nil }
        // 给一个占位标题，列表里不会出现一行空白；
        // 若当前正按某个标签筛选，新片段自动带上这个标签，否则它会立刻从列表里消失。
        let draft = Snippet(title: "新片段", body: "", group: "", tags: selectedTag.map { [$0] } ?? [])
        guard let created = store.saveSnippet(draft) else { return nil }
        snippets.insert(created, at: 0)
        selectedSnippetID = created.id
        return created
    }

    /// 保存编辑中的片段。id 为 0 表示新建。
    func saveSnippet(_ snippet: Snippet) {
        guard let store else { return }
        guard let saved = store.saveSnippet(snippet) else { return }
        if let index = snippets.firstIndex(where: { $0.id == saved.id }) {
            snippets[index] = saved
        } else {
            snippets.insert(saved, at: 0)
        }
        selectedSnippetID = saved.id
    }

    func deleteSnippet(_ snippet: Snippet) {
        guard let store else { return }
        let index = filteredSnippets.firstIndex { $0.id == snippet.id }
        store.deleteSnippet(id: snippet.id)
        reloadSnippets()
        let list = filteredSnippets
        if list.isEmpty {
            selectedSnippetID = nil
        } else if let index {
            selectedSnippetID = list[min(index, list.count - 1)].id
        } else {
            selectedSnippetID = list.first?.id
        }
    }

    func touchSnippet(_ snippet: Snippet) {
        guard let store else { return }
        store.touchSnippet(id: snippet.id)
    }

    /// 全局重命名标签，目标名已存在时自动合并。返回受影响的片段数。
    @discardableResult
    func renameTag(_ tag: String, to newName: String) -> Int {
        guard let store else { return 0 }
        let target = newName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, target != tag else { return 0 }

        let affected = store.renameTag(tag, to: target)
        // 正按旧标签筛选时跟着切到新名字，否则列表会突然变空
        if selectedTag?.caseInsensitiveCompare(tag) == .orderedSame { selectedTag = target }
        reloadSnippets()
        return affected
    }

    /// 从所有片段移除标签。返回受影响的片段数。
    @discardableResult
    func removeTag(_ tag: String) -> Int {
        guard let store else { return 0 }
        let affected = store.removeTag(tag)
        if selectedTag?.caseInsensitiveCompare(tag) == .orderedSame { selectedTag = nil }
        reloadSnippets()
        return affected
    }

    // MARK: - OCR

    /// OCR 完成后把文字回填到内存里的条目，并刷新当前搜索结果。
    func applyOCRText(_ text: String?, to itemID: Int64) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].ocrText = text
    }
}

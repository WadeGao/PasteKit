//
//  HistoryModel.swift
//  PasteKit
//
//  面板的数据与选择状态。历史常驻内存（默认 600 条，约 100KB），
//  所以打开面板是零查询、零等待的。
//
//  派生列表（筛选 / 搜索 / 标签计数）缓存为存储属性，只在输入变化时重算，
//  UI body 里反复读取不会触发全量遍历。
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

    private(set) var items: [ClipboardItem] = [] {
        didSet { rebuildFiltered() }
    }
    private(set) var snippets: [Snippet] = [] {
        didSet {
            rebuildTagCounts()
            rebuildFilteredSnippets()
        }
    }

    var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            rebuildFiltered()
            rebuildFilteredSnippets()
        }
    }
    var filter: HistoryFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            rebuildFiltered()
        }
    }
    var selectedID: Int64?
    var selectedSnippetID: Int64?
    /// 片段模式下的标签筛选；nil 表示全部
    var selectedTag: String? {
        didSet {
            guard selectedTag != oldValue else { return }
            rebuildFilteredSnippets()
        }
    }
    var isVisible: Bool = false

    /// 正在后台做 OCR 的条目，用于面板底部提示与图片卡片的「识别中」状态
    private(set) var ocrPendingIDs: Set<Int64> = []
    var ocrInProgress: Int { ocrPendingIDs.count }

    /// 是否已获得辅助功能权限（决定 ⏎ 是真粘贴还是只复制到剪贴板）
    var canAutoPaste: Bool = true

    /// 刚刚因为缺少权限而没能自动粘贴，面板顶部要说明一句
    var showsPastePermissionNotice: Bool = false

    /// 数据源
    weak var store: HistoryStore?

    // MARK: - 派生缓存

    private(set) var filtered: [ClipboardItem] = []
    private(set) var filteredSnippets: [Snippet] = []
    /// 所有标签及出现次数，按次数降序、同次数按字母序
    private(set) var tagCounts: [(tag: String, count: Int)] = []

    @ObservationIgnored private var filteredIndexByID: [Int64: Int] = [:]
    @ObservationIgnored private var filteredSnippetIndexByID: [Int64: Int] = [:]

    init(store: HistoryStore?) {
        self.store = store
        reload()
    }

    // MARK: - 派生数据

    var isSnippetsMode: Bool { filter.isSnippets }

    /// 全局标签池：按使用次数排序，供输入联想与重命名合并使用
    var allTags: [String] { tagCounts.map(\.tag) }

    /// 标签是否已在标签池里（忽略大小写）
    func existingTag(matching name: String) -> String? {
        let key = Snippet.cleanTag(name).lowercased()
        guard !key.isEmpty else { return nil }
        return allTags.first { $0.lowercased() == key }
    }

    var selectedItem: ClipboardItem? {
        guard let selectedID, let index = filteredIndexByID[selectedID] else { return nil }
        return filtered[index]
    }

    var selectedSnippet: Snippet? {
        guard let selectedSnippetID, let index = filteredSnippetIndexByID[selectedSnippetID] else { return nil }
        return filteredSnippets[index]
    }

    private func rebuildFiltered() {
        let kind = filter.kind
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [ClipboardItem] = []
        result.reserveCapacity(items.count)
        var indexByID: [Int64: Int] = [:]
        for item in items {
            if let kind, item.kind != kind { continue }
            if !needle.isEmpty, !item.matches(needle) { continue }
            indexByID[item.id] = result.count
            result.append(item)
        }
        filtered = result
        filteredIndexByID = indexByID
    }

    private func rebuildFilteredSnippets() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = snippets.filter { snippet in
            if let selectedTag, !snippet.hasTag(selectedTag) { return false }
            guard !needle.isEmpty else { return true }
            return snippet.title.range(of: needle, options: .caseInsensitive) != nil
                || snippet.body.range(of: needle, options: .caseInsensitive) != nil
                || snippet.group.range(of: needle, options: .caseInsensitive) != nil
                || snippet.tags.contains { $0.range(of: needle, options: .caseInsensitive) != nil }
        }
        filteredSnippets = result
        var indexByID: [Int64: Int] = [:]
        for (index, snippet) in result.enumerated() {
            indexByID[snippet.id] = index
        }
        filteredSnippetIndexByID = indexByID
    }

    private func rebuildTagCounts() {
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
        tagCounts = counts.values
            .map { (tag: $0.display, count: $0.count) }
            .sorted { lhs, rhs in
                lhs.count == rhs.count
                    ? lhs.tag.localizedStandardCompare(rhs.tag) == .orderedAscending
                    : lhs.count > rhs.count
            }
    }

    // MARK: - 数据

    private var itemLimit: Int {
        max(200, Preferences.shared.historyLimit)
    }

    func reload() {
        guard let store else { return }
        items = store.recent(limit: itemLimit)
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
            guard let current = selectedSnippetID.flatMap({ filteredSnippetIndexByID[$0] }) else {
                selectedSnippetID = list.first?.id
                return
            }
            let next = min(max(current + delta, 0), list.count - 1)
            selectedSnippetID = list[next].id
            return
        }

        let list = filtered
        guard !list.isEmpty else { selectedID = nil; return }
        guard let current = selectedID.flatMap({ filteredIndexByID[$0] }) else {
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
        let index = filteredIndexByID[item.id]
        store.delete(id: item.id)
        items.removeAll { $0.id == item.id }
        // 删完后把选择落到相邻一条
        let list = filtered
        selectedID = Self.nextIndex(afterRemoving: index, count: list.count).map { list[$0].id }
    }

    /// 删除后该选哪一项：落在被删位置的下一条，越界则落到末尾
    private static func nextIndex(afterRemoving index: Int?, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return 0 }
        return min(index, count - 1)
    }

    func togglePin(_ item: ClipboardItem) {
        guard let store else { return }
        let pinned = !item.isPinned
        store.setPinned(item.id, pinned: pinned)
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var next = items
        next[index].isPinned = pinned
        items = Self.sortedForDisplay(next)
        selectedID = item.id
    }

    private static func sortedForDisplay(_ items: [ClipboardItem]) -> [ClipboardItem] {
        items.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.isPinned != rhs.element.isPinned { return lhs.element.isPinned }
                if lhs.element.updatedAt != rhs.element.updatedAt {
                    return lhs.element.updatedAt > rhs.element.updatedAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    func clearAll(keepPinned: Bool) {
        guard let store else { return }
        store.deleteAll(keepPinned: keepPinned)
        reload()
        selectedID = filtered.first?.id
    }

    /// 新捕获的条目增量更新内存：重复项顶到前面，新项插到未置顶区最前。
    func applyCaptured(_ item: ClipboardItem) {
        var next = items.filter { $0.id != item.id }
        if item.isPinned {
            next.insert(item, at: 0)
        } else {
            let insertIndex = next.firstIndex { !$0.isPinned } ?? next.count
            next.insert(item, at: insertIndex)
        }
        let limit = itemLimit
        if next.count > limit {
            next = Array(next.prefix(limit))
        }
        items = next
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
        let index = filteredSnippetIndexByID[snippet.id]
        store.deleteSnippet(id: snippet.id)
        snippets.removeAll { $0.id == snippet.id }
        let list = filteredSnippets
        selectedSnippetID = Self.nextIndex(afterRemoving: index, count: list.count).map { list[$0].id }
    }

    func touchSnippet(_ snippet: Snippet) {
        guard let store else { return }
        store.touchSnippet(id: snippet.id)
    }

    /// 全局重命名标签，目标名已存在时自动合并。返回受影响的片段数。
    @discardableResult
    func renameTag(_ tag: String, to newName: String) -> Int {
        guard let store else { return 0 }
        let target = Snippet.cleanTag(newName)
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

    func beginOCR(itemID: Int64) {
        ocrPendingIDs.insert(itemID)
    }

    /// OCR 结束后清掉进行中标记，并把文字回填到内存里的条目。
    func finishOCR(itemID: Int64, text: String?) {
        ocrPendingIDs.remove(itemID)
        applyOCRText(text, to: itemID)
    }

    /// OCR 完成后把文字回填到内存里的条目，并刷新当前搜索结果。
    func applyOCRText(_ text: String?, to itemID: Int64) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].ocrText = text
    }
}

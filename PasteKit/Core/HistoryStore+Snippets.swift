//
//  HistoryStore+Snippets.swift
//  PasteKit
//
//  常用片段的读写。放在同一个数据库里，但独立成表，
//  不会被「最多保留 N 条」的裁剪逻辑删掉。
//

import Foundation

extension HistoryStore {

    /// 全部片段，按分组名再按更新时间排序，方便列表按组展示。
    func snippets() -> [Snippet] {
        lock.lock(); defer { lock.unlock() }
        var result: [Snippet] = []
        do {
            let stmt = try database.prepare("""
            SELECT id, title, body, group_name, use_count, created_at, updated_at, tags
            FROM snippets
            ORDER BY (group_name = '') ASC, group_name COLLATE NOCASE ASC, updated_at DESC;
            """)
            while try stmt.step() { result.append(Self.decodeSnippet(stmt)) }
        } catch {
            NSLog("PasteKit 读取片段失败: \(error)")
        }
        return result
    }

    /// 现有分组名（去重、去掉空值），用于编辑时的自动补全。
    func snippetGroups() -> [String] {
        lock.lock(); defer { lock.unlock() }
        var groups: [String] = []
        do {
            let stmt = try database.prepare("""
            SELECT DISTINCT group_name FROM snippets
            WHERE group_name <> '' ORDER BY group_name COLLATE NOCASE ASC;
            """)
            while try stmt.step() {
                if let name = stmt.text(0), !name.isEmpty { groups.append(name) }
            }
        } catch {
            NSLog("PasteKit 读取片段分组失败: \(error)")
        }
        return groups
    }

    /// 新建或更新片段。id 为 0 时视为新建。
    @discardableResult
    func saveSnippet(_ snippet: Snippet) -> Snippet? {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let tagsJSON = Self.encodeTags(snippet.normalizedTags)
        do {
            if snippet.id == 0 {
                let stmt = try database.prepare("""
                INSERT INTO snippets (title, body, group_name, use_count, created_at, updated_at, tags)
                VALUES (?, ?, ?, 0, ?, ?, ?);
                """)
                stmt.bind(1, snippet.title)
                stmt.bind(2, snippet.body)
                stmt.bind(3, snippet.group)
                stmt.bind(4, now.timeIntervalSince1970)
                stmt.bind(5, now.timeIntervalSince1970)
                if let tagsJSON { stmt.bind(6, tagsJSON) } else { stmt.bindNull(6) }
                try stmt.step()

                var created = snippet
                created.id = database.lastInsertRowID()
                created.tags = snippet.normalizedTags
                created.createdAt = now
                created.updatedAt = now
                return created
            } else {
                let stmt = try database.prepare("""
                UPDATE snippets SET title = ?, body = ?, group_name = ?, updated_at = ?, tags = ?
                WHERE id = ?;
                """)
                stmt.bind(1, snippet.title)
                stmt.bind(2, snippet.body)
                stmt.bind(3, snippet.group)
                stmt.bind(4, now.timeIntervalSince1970)
                if let tagsJSON { stmt.bind(5, tagsJSON) } else { stmt.bindNull(5) }
                stmt.bind(6, snippet.id)
                try stmt.step()

                var updated = snippet
                updated.tags = snippet.normalizedTags
                updated.updatedAt = now
                return updated
            }
        } catch {
            NSLog("PasteKit 保存片段失败: \(error)")
            return nil
        }
    }

    func deleteSnippet(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("DELETE FROM snippets WHERE id = ?;")
            stmt.bind(1, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 删除片段失败: \(error)")
        }
    }

    /// 使用一次：累加计数并把它顶到同组前面
    func touchSnippet(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("UPDATE snippets SET use_count = use_count + 1, updated_at = ? WHERE id = ?;")
            stmt.bind(1, Date().timeIntervalSince1970)
            stmt.bind(2, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 更新片段使用次数失败: \(error)")
        }
    }

    func snippetCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("SELECT COUNT(*) FROM snippets;")
            if try stmt.step() { return stmt.int(0) }
        } catch { }
        return 0
    }

    // MARK: - 标签维护

    /// 把标签 `tag` 全局改名为 `newTag`。目标名已存在时自动合并成同一个标签。
    /// 返回被改动的片段数。不改 updated_at，避免重命名把整个列表顺序打乱。
    @discardableResult
    func renameTag(_ tag: String, to newTag: String) -> Int {
        let target = newTag
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return 0 }
        let source = tag.lowercased()
        return rewriteTags { tags in
            tags.map { $0.lowercased() == source ? target : $0 }
        }
    }

    /// 从所有片段里移除标签，返回被改动的片段数。
    @discardableResult
    func removeTag(_ tag: String) -> Int {
        let target = tag.lowercased()
        return rewriteTags { tags in
            tags.filter { $0.lowercased() != target }
        }
    }

    /// 读全部标签、按 transform 改写、只写回真正变了的行。
    private func rewriteTags(_ transform: ([String]) -> [String]) -> Int {
        lock.lock(); defer { lock.unlock() }
        var changed = 0
        do {
            var rows: [(id: Int64, tags: [String])] = []
            let select = try database.prepare("SELECT id, tags FROM snippets;")
            while try select.step() {
                rows.append((select.int64(0), Self.decodeTags(select.text(1))))
            }
            guard !rows.isEmpty else { return 0 }

            try database.transaction {
                let update = try database.prepare("UPDATE snippets SET tags = ? WHERE id = ?;")
                for row in rows {
                    let current = Snippet.normalize(tags: row.tags)
                    let next = Snippet.normalize(tags: transform(current))
                    guard next != current else { continue }
                    if let json = Self.encodeTags(next) { update.bind(1, json) } else { update.bindNull(1) }
                    update.bind(2, row.id)
                    try update.step()
                    update.reset()
                    changed += 1
                }
            }
        } catch {
            NSLog("PasteKit 更新标签失败: \(error)")
        }
        return changed
    }

    // MARK: - 标签编解码

    /// 标签存成 JSON 数组，避免标签里出现逗号时被拆坏。
    static func encodeTags(_ tags: [String]) -> String? {
        guard !tags.isEmpty,
              let data = try? JSONEncoder().encode(tags),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    static func decodeTags(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let tags = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return tags
    }

    private static func decodeSnippet(_ stmt: SQLiteStatement) -> Snippet {
        Snippet(
            id: stmt.int64(0),
            title: stmt.text(1) ?? "",
            body: stmt.text(2) ?? "",
            group: stmt.text(3) ?? "",
            tags: Self.decodeTags(stmt.text(7)),
            useCount: stmt.int(4),
            createdAt: Date(timeIntervalSince1970: stmt.double(5)),
            updatedAt: Date(timeIntervalSince1970: stmt.double(6))
        )
    }
}

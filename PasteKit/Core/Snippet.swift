//
//  Snippet.swift
//  PasteKit
//
//  常用片段：邮箱、发票抬头、常用 SQL、Prompt 模板这类反复要用的内容。
//  与剪贴板历史分开存放，不会被历史条数上限裁剪掉。
//

import Foundation

struct Snippet: Identifiable, Sendable, Equatable, Hashable {
    var id: Int64
    var title: String
    var body: String
    /// 分组 / 标签。空字符串视作未分组。
    var group: String
    /// 多标签，可与分组交叉分类（例如 #工作 #客户A）
    var tags: [String]
    var useCount: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: Int64 = 0,
        title: String = "",
        body: String = "",
        group: String = "",
        tags: [String] = [],
        useCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.group = group
        self.tags = tags
        self.useCount = useCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - 展示辅助

extension Snippet {

    var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedGroup: String {
        group.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 去掉空白、去重、保持输入顺序的标签列表
    var normalizedTags: [String] { Self.normalize(tags: tags) }

    /// 清理单个标签：去首尾空白、去 # 前缀、再收一次空白。
    /// 输入、联想、重命名、合并、查询都走这一套规则，避免各处抄一遍。
    static func cleanTag(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 规范化任意标签列表：去空白、去 # 前缀、忽略大小写去重。
    /// 重命名 / 删除标签时也要走同一套规则，否则会漏掉带空格的旧数据。
    static func normalize(tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in tags {
            let tag = cleanTag(raw)
            guard !tag.isEmpty else { continue }
            let key = tag.lowercased()
            if seen.insert(key).inserted { result.append(tag) }
        }
        return result
    }

    func hasTag(_ tag: String) -> Bool {
        let key = tag.lowercased()
        guard !key.isEmpty else { return false }
        return tags.contains { Self.cleanTag($0).lowercased() == key }
    }

    /// 列表主标题：优先用用户起的名字，否则取正文首行
    var displayTitle: String {
        if !trimmedTitle.isEmpty { return trimmedTitle }
        for line in body.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return "未命名片段"
    }

    /// 列表副标题：正文首行 + 使用次数
    var previewText: String {
        let flattened = body
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        if !trimmedTitle.isEmpty, !flattened.isEmpty {
            return flattened.count > 60 ? String(flattened.prefix(60)) + "…" : flattened
        }
        return useCount > 0 ? "已使用 \(useCount) 次" : "尚未使用"
    }
}

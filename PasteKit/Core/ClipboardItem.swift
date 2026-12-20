//
//  ClipboardItem.swift
//  PasteKit
//
//  一条剪贴历史。刻意做成轻量 struct —— 面板里同时存在几百条也不会产生额外开销。
//

import Foundation
import AppKit

enum ClipboardKind: Int, Codable, Sendable, CaseIterable {
    case text = 0
    case link = 1
    case image = 2
    case file = 3

    var label: String {
        switch self {
        case .text: "文本"
        case .link: "链接"
        case .image: "图片"
        case .file: "文件"
        }
    }

    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        }
    }
}

/// 富文本的原始格式。粘贴时若用户要求保留格式，就按这里写回剪贴板。
enum RichTextKind: String, Codable, Sendable {
    case rtf
    case html

    var pasteboardType: NSPasteboard.PasteboardType {
        switch self {
        case .rtf: .rtf
        case .html: .html
        }
    }
}

struct ClipboardItem: Identifiable, Sendable, Equatable {
    var id: Int64
    var kind: ClipboardKind

    /// 主内容。链接类型下这里是消毒后的文本。
    var body: String
    /// 链接类型下保存原始文本（未消毒），其它类型为 nil
    var rawBody: String?
    /// 图片文件在 Blobs 目录中的相对文件名
    var imageFile: String?
    /// 缩略图文件名
    var thumbFile: String?
    var sourceApp: String?
    var sourceBundle: String?
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var useCount: Int
    var byteSize: Int
    var isSanitized: Bool
    var fingerprint: String

    /// 图片条目离线 OCR 出来的文字，同时用于搜索索引
    var ocrText: String?
    /// 富文本原始数据（.rtf / .html）的文件名，用于「保留格式粘贴」
    var richFile: String?
    var richType: RichTextKind?

    init(
        id: Int64 = 0,
        kind: ClipboardKind,
        body: String,
        rawBody: String? = nil,
        imageFile: String? = nil,
        thumbFile: String? = nil,
        sourceApp: String? = nil,
        sourceBundle: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        useCount: Int = 0,
        byteSize: Int = 0,
        isSanitized: Bool = false,
        fingerprint: String = "",
        ocrText: String? = nil,
        richFile: String? = nil,
        richType: RichTextKind? = nil
    ) {
        self.id = id
        self.kind = kind
        self.body = body
        self.rawBody = rawBody
        self.imageFile = imageFile
        self.thumbFile = thumbFile
        self.sourceApp = sourceApp
        self.sourceBundle = sourceBundle
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.useCount = useCount
        self.byteSize = byteSize
        self.isSanitized = isSanitized
        self.fingerprint = fingerprint
        self.ocrText = ocrText
        self.richFile = richFile
        self.richType = richType
    }
}

// MARK: - 展示辅助

extension ClipboardItem {

    /// 列表里显示的一行文字：压平换行、收敛空白
    var singleLineText: String {
        guard kind != .image else { return "图片" }
        let flattened = body
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        var result = ""
        var lastWasSpace = false
        for ch in flattened {
            let isSpace = ch == " "
            if isSpace && lastWasSpace { continue }
            result.append(ch)
            lastWasSpace = isSpace
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 首行文本（压平空白）。多行内容只取第一行，更像人在看一叠便签。
    var firstLineText: String {
        guard kind != .image else { return "图片" }
        for line in body.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    /// 非空行数
    var lineCount: Int {
        body.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }

    /// 主标题：文件取末级名称，链接取域名+路径，文本取首行
    var displayTitle: String {
        switch kind {
        case .image:
            return "图片"
        case .file:
            let first = body.split(separator: "\n").first.map(String.init) ?? body
            return (first as NSString).lastPathComponent
        case .link:
            guard let url = URL(string: body), let host = url.host else { return firstLineText }
            return Self.strippedHost(host) + Self.shortPath(url)
        case .text:
            return firstLineText
        }
    }

    /// 链接拆成「域名」和「路径」两段，行内用不同深浅显示
    var linkParts: (host: String, rest: String)? {
        guard kind == .link, let url = URL(string: body), let host = url.host else { return nil }
        return (Self.strippedHost(host), Self.shortPath(url))
    }

    private static func strippedHost(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func shortPath(_ url: URL) -> String {
        var path = url.path
        if path == "/" { path = "" }
        if let query = url.query, !query.isEmpty {
            path += "?" + (query.count > 24 ? String(query.prefix(24)) + "…" : query)
        }
        return path
    }

    /// 副标题行：来源应用 · 时间
    var metaText: String {
        var parts: [String] = []
        if let sourceApp, !sourceApp.isEmpty { parts.append(sourceApp) }
        parts.append(RelativeTime.string(from: updatedAt))
        return parts.joined(separator: " · ")
    }

    /// 文本类内容的附加信息（字数 / 尺寸）
    var detailText: String? {
        switch kind {
        case .text:
            if lineCount > 1 { return "\(lineCount) 行" }
            let count = body.count
            return count > 1 ? "\(count) 字符" : nil
        case .link:
            let count = body.count
            return count > 1 ? "\(count) 字符" : nil
        case .image:
            return ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)
        case .file:
            let n = body.split(separator: "\n").count
            return n > 1 ? "\(n) 个文件" : nil
        }
    }

    var host: String? {
        guard kind == .link, let url = URL(string: body) else { return nil }
        return url.host
    }

    var fileURLs: [URL] {
        body.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    // MARK: OCR 与富文本

    var hasOCRText: Bool {
        guard let ocrText else { return false }
        return !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// OCR 文字的单行摘要，用于列表副标题
    var ocrSummary: String? {
        guard hasOCRText, let ocrText else { return nil }
        let flattened = ocrText
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        guard !flattened.isEmpty else { return nil }
        return flattened.count > 40 ? String(flattened.prefix(40)) + "…" : flattened
    }

    var hasRichText: Bool {
        richFile != nil && richType != nil
    }

    /// 参与搜索的全部文本（正文 + 来源应用 + OCR）
    var searchableText: String {
        var parts = [body]
        if let sourceApp, !sourceApp.isEmpty { parts.append(sourceApp) }
        if let ocrText, !ocrText.isEmpty { parts.append(ocrText) }
        return parts.joined(separator: "\n")
    }
}

// MARK: - 相对时间

enum RelativeTime {

    /// 只读格式化调用是线程安全的；表单器本身不是 Sendable，用 nonisolated(unsafe) 跳过并发检查
    nonisolated(unsafe) private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        f.locale = Locale(identifier: "zh_Hans_CN")
        return f
    }()

    private static let justNowSeconds: TimeInterval = 45
    private static let oneHourSeconds: TimeInterval = 3600
    private static let secondsPerMinute: TimeInterval = 60

    static func string(from date: Date) -> String {
        let delta = Date().timeIntervalSince(date)
        if delta < justNowSeconds { return "刚刚" }
        if delta < oneHourSeconds { return "\(Int(delta / secondsPerMinute)) 分钟前" }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

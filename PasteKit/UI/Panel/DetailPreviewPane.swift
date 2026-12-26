//
//  DetailPreviewPane.swift
//  PasteKit
//
//  右侧富预览检查器：文本 / 链接消毒对比 / 图片与 OCR / 文件路径。
//  文件探测、全文加载、高亮与链接分析都在 .task(id:) 里完成，
//  body 里不做同步磁盘 I/O，也不每次重算。
//

import SwiftUI
import AppKit

struct FilePreviewInfo: Identifiable, Sendable, Equatable {
    let url: URL
    let exists: Bool
    let isDirectory: Bool

    var id: URL { url }

    /// 在后台线程探测文件是否存在、是否为目录
    nonisolated static func load(_ urls: [URL]) -> [FilePreviewInfo] {
        urls.map { url in
            let exists = FileManager.default.fileExists(atPath: url.path)
            let isDirectory = exists
                ? ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
                : false
            return FilePreviewInfo(url: url, exists: exists, isDirectory: isDirectory)
        }
    }
}

private struct EmbeddedLinkInfo: Sendable, Equatable {
    let sanitized: String
    let removedCount: Int
}

private struct LinkAnalysis: Sendable, Equatable {
    let raw: String
    let ruleName: String?
    let removedParams: [String]
}

private struct AnalysisResult: Sendable {
    let key: AnalysisKey
    let fullText: String
    let useMonospace: Bool
    let textHighlight: AttributedString?
    let embeddedLink: EmbeddedLinkInfo?
    let linkHighlight: AttributedString?
    let linkAnalysis: LinkAnalysis?
}

private struct AnalysisKey: Hashable, Sendable {
    let itemID: Int64
    let query: String
    let rules: SanitizerRules
}

private struct FilePreviewState: Equatable {
    var itemID: Int64?
    var infos: [FilePreviewInfo] = []
}

struct DetailPreviewPane: View {

    let item: ClipboardItem
    let query: String
    let store: HistoryStore
    let sanitizerRules: SanitizerRules
    let isOCRInProgress: Bool

    var onActivate: (Bool) -> Void
    var onActivatePlainText: () -> Void
    var onActivateOriginal: () -> Void
    var onTogglePin: () -> Void
    var onDelete: () -> Void
    var onOpenLink: () -> Void
    var onExtractOCR: () -> Void
    var onCopyText: (String) -> Void

    @State private var analysis: AnalysisResult?
    @State private var monospaceOverride: Bool?
    @State private var filePreview = FilePreviewState()
    @State private var copied: CopyTarget?
    @State private var copyResetTask: Task<Void, Never>?

    private enum CopyTarget {
        case ocr, link
    }

    var body: some View {
        VStack(spacing: 0) {
            inspectorHeader
            Divider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    previewContent
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            inspectorFooter
        }
        .task(id: analysisKey) {
            await loadAnalysis()
        }
        .task(id: item.id) {
            await loadFilePreview()
        }
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private var analysisKey: AnalysisKey {
        AnalysisKey(itemID: item.id, query: query, rules: sanitizerRules)
    }

    private var activeAnalysis: AnalysisResult? {
        guard let analysis, analysis.key == analysisKey else { return nil }
        return analysis
    }

    // MARK: - 异步加载

    private func loadAnalysis() async {
        let item = self.item
        let query = self.query
        let rules = self.sanitizerRules
        let key = analysisKey
        let store = self.store

        let fullText: String
        if item.kind == .text, store.isTruncated(item) {
            fullText = store.fullBody(id: item.id) ?? item.body
        } else {
            fullText = item.body
        }

        let result = await Task.detached(priority: .userInitiated) { () -> AnalysisResult in
            var useMonospace = false
            var textHighlight: AttributedString?
            var embeddedLink: EmbeddedLinkInfo?
            var linkHighlight: AttributedString?
            var linkAnalysis: LinkAnalysis?

            switch item.kind {
            case .text:
                textHighlight = Self.highlightedString(fullText, query: query)
                if let url = URLSanitizer.extractFirstURL(from: fullText),
                   let check = URLSanitizer.sanitize(url, rules: rules), check.changed {
                    embeddedLink = EmbeddedLinkInfo(sanitized: check.sanitized, removedCount: check.removedParams.count)
                }
                useMonospace = Self.looksLikeCode(fullText)
            case .link:
                linkHighlight = Self.highlightedString(item.body, query: query)
                if item.isSanitized, let raw = item.rawBody, raw != item.body {
                    let parsed = URLSanitizer.sanitize(raw, rules: rules)
                    let removedParams = parsed?.removedParams.isEmpty == false
                        ? (parsed?.removedParams ?? [])
                        : Self.diffQueryParamNames(raw: raw, clean: item.body)
                    linkAnalysis = LinkAnalysis(
                        raw: raw,
                        ruleName: RuleNameDisplay.title(for: parsed?.matchedRule),
                        removedParams: removedParams
                    )
                }
            default:
                useMonospace = Self.looksLikeCode(fullText)
            }

            return AnalysisResult(
                key: key,
                fullText: fullText,
                useMonospace: useMonospace,
                textHighlight: textHighlight,
                embeddedLink: embeddedLink,
                linkHighlight: linkHighlight,
                linkAnalysis: linkAnalysis
            )
        }.value

        guard !Task.isCancelled else { return }
        analysis = result
    }

    private func loadFilePreview() async {
        monospaceOverride = nil
        copied = nil
        copyResetTask?.cancel()
        guard item.kind == .file else {
            filePreview = FilePreviewState(itemID: item.id, infos: [])
            return
        }
        let itemID = item.id
        let urls = item.fileURLs
        let infos = await Task.detached(priority: .userInitiated) {
            FilePreviewInfo.load(urls)
        }.value
        guard !Task.isCancelled else { return }
        filePreview = FilePreviewState(itemID: itemID, infos: infos)
    }

    private func copy(_ text: String, as target: CopyTarget) {
        onCopyText(text)
        copied = target
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = nil
        }
    }

    // MARK: - 头部

    private var inspectorHeader: some View {
        HStack(spacing: 8) {
            Label(item.kind.label, systemImage: item.kind.symbolName)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)

            if item.isPinned {
                StatusPill(title: "已置顶", symbol: "pin.fill", tint: .orange)
            }

            Spacer(minLength: 4)

            if item.kind == .text {
                let monospaced = monospaceOverride ?? activeAnalysis?.useMonospace ?? false
                Button {
                    monospaceOverride = !monospaced
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(monospaced ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(monospaced ? "切换为正文字体" : "切换为等宽字体")
            }

            if item.kind == .link {
                Button(action: onOpenLink) {
                    Image(systemName: "safari")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在浏览器中打开")
            }

            if item.kind == .file {
                Button {
                    let urls: [URL]
                    if filePreview.itemID == item.id {
                        urls = filePreview.infos.filter(\.exists).map(\.url)
                    } else {
                        urls = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
                    }
                    if !urls.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(urls)
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")
            }

            Button(action: onTogglePin) {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .font(.subheadline)
                    .foregroundStyle(item.isPinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(item.isPinned ? "取消置顶" : "置顶此条记录")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("删除 (⌫)")
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    @ViewBuilder
    private var previewContent: some View {
        switch item.kind {
        case .text:
            textPreview
        case .link:
            linkPreview
        case .image:
            VStack(alignment: .leading, spacing: 12) {
                ImageDetailPreview(
                    rawURL: store.blobStore.rawImageFileURL(for: item),
                    fallbackURL: store.blobStore.displayFileURL(for: item),
                    maxHeight: item.hasOCRText ? 150 : 210
                )
                ocrCard
            }
        case .file:
            filePreviewContent
        }
    }

    // MARK: 图片 OCR

    @ViewBuilder
    private var ocrCard: some View {
        if isOCRInProgress {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("识别中…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary.opacity(0.3))
            )
        } else if item.hasOCRText, let text = item.ocrText {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("图片里的文字", systemImage: "text.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button(copied == .ocr ? "已复制" : "复制文字") {
                        copy(text, as: .ocr)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Text(text)
                    .font(.callout)
                    .lineSpacing(3)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.quaternary.opacity(0.42))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 0.5)
                    )
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("未识别出文字")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("重试") {
                    onExtractOCR()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("重新识别图片文字并粘贴")
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary.opacity(0.3))
            )
        }
    }

    // MARK: 文本预览（带搜索词高亮）

    private var textPreview: some View {
        let active = activeAnalysis
        let content = active?.fullText ?? item.body
        let highlighted = active?.textHighlight ?? AttributedString(content)
        let monospaced = monospaceOverride ?? active?.useMonospace ?? false
        return VStack(alignment: .leading, spacing: 10) {
            Text(highlighted)
                .font(monospaced
                    ? .system(.callout, design: .monospaced)
                    : .body)
                .lineSpacing(3.5)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.42))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5)
                )

            if let embedded = active?.embeddedLink {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "link.badge.plus")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                        Text("文本内含可消毒链接（共 \(embedded.removedCount) 个追踪参数）")
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 0)
                        Button(copied == .link ? "已复制" : "复制干净链接") {
                            copy(embedded.sanitized, as: .link)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Text(embedded.sanitized)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.5)
                )
            }
        }
    }

    // MARK: 链接预览与 URL 消毒详情

    @ViewBuilder
    private var linkPreview: some View {
        let active = activeAnalysis
        let highlighted = active?.linkHighlight ?? AttributedString(item.body)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.isSanitized ? "消毒后的干净链接" : "链接地址")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开链接", action: onOpenLink)
                        .buttonStyle(.link)
                        .font(.subheadline)
                }

                Text(highlighted)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.quaternary.opacity(0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 0.5)
                    )
            }

            if item.isSanitized, let raw = item.rawBody, raw != item.body {
                if let linkAnalysis = active?.linkAnalysis {
                    SanitizationDiffCard(
                        raw: linkAnalysis.raw,
                        ruleName: linkAnalysis.ruleName,
                        removedParams: linkAnalysis.removedParams,
                        onActivateOriginal: onActivateOriginal
                    )
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: sanitizerRules.enabled ? "checkmark.circle" : "pause.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(sanitizerRules.enabled
                        ? "此链接未命中追踪参数规则，已保持原样。"
                        : "链接自动消毒已关闭，未对此链接进行处理。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: 文件预览

    @ViewBuilder
    private var filePreviewContent: some View {
        if filePreview.itemID == item.id {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(filePreview.infos) { info in
                    HStack(alignment: .top, spacing: 10) {
                        GlyphTile(symbol: info.isDirectory ? "folder" : "doc", size: 30)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(info.url.lastPathComponent)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !info.exists {
                                    StatusPill(title: "文件已不存在", tint: .red)
                                }
                            }
                            Text(info.url.path)
                                .font(.system(.subheadline, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.quaternary.opacity(0.42))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 0.5)
                    )
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
    }

    // MARK: 检查器底部元信息与快捷操作

    private var inspectorFooter: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if let source = item.sourceApp, !source.isEmpty {
                        Text(source)
                            .fontWeight(.medium)
                        Text("·")
                            .foregroundStyle(.tertiary)
                    }
                    Text(Self.timestampString(for: item.updatedAt))
                    if let detail = item.detailText {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(detail)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if item.useCount > 0 {
                    Text("已使用 \(item.useCount) 次")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            if item.hasRichText {
                Button("纯文本") {
                    onActivatePlainText()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("只粘贴纯文本，丢弃字体与背景色 (⇧⏎)")
            }

            Button("仅复制") {
                onActivate(true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("仅复制到剪贴板 (⌘⏎)")

            Button("粘贴") {
                onActivate(false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("粘贴到当前应用 (⏎)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: 辅助方法

    private static let exactTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private static func timestampString(for date: Date) -> String {
        let rel = RelativeTime.string(from: date)
        let abs = exactTimeFormatter.string(from: date)
        return "\(rel) (\(abs))"
    }

    nonisolated private static func looksLikeCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return true }
        return codeMarkers.contains { trimmed.localizedCaseInsensitiveContains($0) }
    }

    nonisolated private static let codeMarkers = [
        "SELECT ", "INSERT ", "UPDATE ", "DELETE ", "npm ", "git ", "curl ",
        "func ", "struct ", "import ", "=>", "://",
    ]

    nonisolated private static func highlightedString(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attributed }

        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart..<attributed.endIndex].range(of: needle, options: [.caseInsensitive]) {
            attributed[range].backgroundColor = Color.accentColor.opacity(0.24)
            attributed[range].foregroundColor = .primary
            searchStart = range.upperBound
        }
        return attributed
    }

    nonisolated private static func diffQueryParamNames(raw: String, clean: String) -> [String] {
        func extractKeys(_ text: String) -> [String] {
            guard let qIndex = text.firstIndex(of: "?") else { return [] }
            let afterQ = text[text.index(after: qIndex)...]
            let queryPart = afterQ.split(separator: "#", maxSplits: 1).first ?? afterQ
            return queryPart.split(separator: "&").compactMap { pair in
                let name = pair.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
                return name.isEmpty ? nil : name
            }
        }
        let cleanSet = Set(extractKeys(clean).map { $0.lowercased() })
        var seen = Set<String>()
        var removed: [String] = []
        for key in extractKeys(raw) {
            let lower = key.lowercased()
            if !cleanSet.contains(lower) && seen.insert(lower).inserted {
                removed.append(key)
            }
        }
        return removed
    }
}

// MARK: - URL 消毒对比卡片

private struct SanitizationDiffCard: View {

    let raw: String
    let ruleName: String?
    let removedParams: [String]
    let onActivateOriginal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Label("URL 消毒详情", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)

                if let ruleName {
                    StatusPill(title: ruleName, tint: .secondary)
                }

                Spacer()

                Button("粘贴原文 (⌥⏎)", action: onActivateOriginal)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            if !removedParams.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("已移除 \(removedParams.count) 个追踪参数")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    FlowLayout(spacing: 5, lineSpacing: 5) {
                        ForEach(Array(removedParams.enumerated()), id: \.offset) { _, param in
                            TokenChip(text: param, tint: .red, fillOpacity: 0.09, strikethrough: true)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("原始链接")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(raw)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.green.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.green.opacity(0.22), lineWidth: 0.5)
        )
    }
}

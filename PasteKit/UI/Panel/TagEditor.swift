//
//  TagEditor.swift
//  PasteKit
//
//  标签编辑器：已选标签排成可删除的胶囊，下面一行输入新标签。
//  回车或输入逗号即提交，支持一次粘贴多个（用逗号分隔）。
//  输入时会从全局标签池里联想已有标签，↑↓ 选择、Tab 补全、Esc 收起。
//

import SwiftUI

struct TagEditor: View {

    @Binding var tags: [String]
    /// 全局标签池，用于输入联想
    var suggestions: [String] = []
    var placeholder: String = "添加标签，回车确认"

    @State private var input: String = ""
    @State private var highlighted: Int = 0
    /// 用户是否用 ↑↓ 或鼠标真正挑中了某一项（决定 ⏎ 是采纳联想还是提交原文）
    @State private var highlightActive = false
    @State private var rowSize: CGSize = .zero
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !tags.isEmpty {
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(tags, id: \.self) { tag in
                        chip(tag)
                    }
                }
            }

            inputRow
        }
    }

    // MARK: - 输入行

    private var inputRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "number")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)

            TextField(placeholder, text: $input)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .labelsHidden()
                .focused($isFocused)
                .onSubmit { submit() }
                .onKeyPress(.downArrow) { moveHighlight(1) }
                .onKeyPress(.upArrow) { moveHighlight(-1) }
                .onKeyPress(.tab) { completeHighlighted() }
                .onKeyPress(.escape) { dismissSuggestions() }

            if !input.isEmpty {
                Button {
                    commit()
                } label: {
                    Image(systemName: "arrow.turn.down.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("添加标签")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { rowSize = proxy.size }
                    .onChange(of: proxy.size) { _, newValue in rowSize = newValue }
            }
        )
        .overlay(alignment: .topLeading) {
            if isFocused, !matches.isEmpty {
                suggestionList
                    .frame(width: max(rowSize.width, 150))
                    .offset(y: rowSize.height + 3)
                    .transition(.opacity)
            }
        }
        // 联想列表要盖住下面的正文编辑区，必须画在它上面
        .zIndex(1)
        .onChange(of: input) { _, newValue in
            highlighted = 0
            highlightActive = false
            // 输入逗号（中英文）时直接提交，符合标签输入的习惯
            if newValue.contains(",") || newValue.contains("，") {
                commit()
            }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { highlighted = 0 }
        }
    }

    // MARK: - 联想列表

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(matches.enumerated()), id: \.element) { index, tag in
                let isHighlighted = highlightActive && index == highlighted
                Button {
                    accept(tag)
                } label: {
                    HStack(spacing: 5) {
                        Text("#\(tag)")
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isHighlighted {
                            Image(systemName: "return")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isHighlighted ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        highlighted = index
                        highlightActive = true
                    }
                }
            }
        }
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 9, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
    }

    /// 标签池里与当前输入相关、且尚未选中的标签：前缀匹配优先，其次包含匹配
    private var matches: [String] {
        Self.suggestions(for: input, pool: suggestions, selected: tags)
    }

    /// 联想规则（纯函数，方便单测）：去重、排除已选、前缀匹配排在包含匹配前面
    static func suggestions(
        for query: String,
        pool: [String],
        selected: [String],
        limit: Int = 5
    ) -> [String] {
        let key = clean(query).lowercased()
        guard !key.isEmpty else { return [] }
        let taken = Set(selected.map { $0.lowercased() })
        let available = pool.filter { !taken.contains($0.lowercased()) }

        let prefix = available.filter { $0.lowercased().hasPrefix(key) }
        let rest = available.filter {
            !$0.lowercased().hasPrefix(key) && $0.lowercased().contains(key)
        }

        var seen = Set<String>()
        return (prefix + rest)
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(limit)
            .map { $0 }
    }

    private func moveHighlight(_ delta: Int) -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        let count = matches.count
        guard highlightActive else {
            // 第一次按方向键：↓ 落在第一条，↑ 落在最后一条
            highlightActive = true
            highlighted = delta > 0 ? 0 : count - 1
            return .handled
        }
        highlighted = (highlighted + delta + count) % count
        return .handled
    }

    private func completeHighlighted() -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        accept(matches[min(highlighted, matches.count - 1)])
        return .handled
    }

    private func dismissSuggestions() -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        input = ""
        return .handled
    }

    /// 回车：用户用 ↑↓ 挑过联想就采纳它，否则按输入框里的原文提交
    private func submit() {
        if highlightActive, matches.indices.contains(highlighted) {
            accept(matches[highlighted])
        } else {
            commit()
        }
    }

    private func accept(_ tag: String) {
        guard !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else {
            input = ""
            return
        }
        tags.append(tag)
        input = ""
        highlighted = 0
        highlightActive = false
        isFocused = true
    }

    // MARK: - 胶囊

    private func chip(_ tag: String) -> some View {
        HStack(spacing: 3) {
            Text("#\(tag)")
                .font(.system(size: 10.5, weight: .medium))
            Button {
                remove(tag)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("移除标签")
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.accentColor.opacity(0.12))
        )
        .fixedSize()
    }

    // MARK: - 提交

    private func commit() {
        let pieces = input
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { String($0) }
        guard !pieces.isEmpty else { input = ""; return }

        var merged = tags
        for piece in pieces {
            let tag = Self.clean(piece)
            guard !tag.isEmpty else { continue }
            if !merged.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                merged.append(tag)
            }
        }
        tags = merged
        input = ""
        highlighted = 0
    }

    private func remove(_ tag: String) {
        tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    private static func clean(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

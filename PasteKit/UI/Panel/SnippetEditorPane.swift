//
//  SnippetEditorPane.swift
//  PasteKit
//
//  右侧片段编辑器：标题、分组、标签、正文与保存防抖。
//

import SwiftUI

struct SnippetEditorPane: View {

    let snippet: Snippet
    /// 全局标签池，标签输入时联想用
    let suggestions: [String]

    var onSave: (Snippet) -> Void
    var onActivate: (Bool) -> Void
    var onDelete: () -> Void

    @State private var draft: Snippet
    @State private var useMonospace = false
    @State private var saveTask: Task<Void, Never>?

    init(
        snippet: Snippet,
        suggestions: [String],
        onSave: @escaping (Snippet) -> Void,
        onActivate: @escaping (Bool) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.snippet = snippet
        self.suggestions = suggestions
        self.onSave = onSave
        self.onActivate = onActivate
        self.onDelete = onDelete
        _draft = State(initialValue: snippet)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            editor
            Divider()
            footer
        }
        .onChange(of: draft) { _, newValue in
            // 输入停下来再落盘，避免每敲一个字都写一次数据库
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                onSave(newValue)
            }
        }
        .onDisappear {
            saveTask?.cancel()
            onSave(draft)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bookmark.fill")
                .font(.callout)
                .foregroundStyle(Color.accentColor)

            TextField("片段标题", text: $draft.title)
                .textFieldStyle(.plain)
                .font(.body.weight(.medium))
                .labelsHidden()

            Spacer(minLength: 6)

            Button {
                useMonospace.toggle()
            } label: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(useMonospace ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(useMonospace ? "切换为正文字体" : "切换为等宽字体")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("删除片段")
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("分组")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("可留空，或输入新分组名", text: $draft.group)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                Spacer(minLength: 0)
            }

            TagEditor(tags: $draft.tags, suggestions: suggestions)

            TextEditor(text: $draft.body)
                .font(useMonospace
                    ? .system(.callout, design: .monospaced)
                    : .body)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.36))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5)
                )
                .overlay(alignment: .topLeading) {
                    if draft.body.isEmpty {
                        Text("片段正文")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
        }
        .padding(14)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("\(draft.body.count) 字符")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if draft.useCount > 0 {
                Text("· 已使用 \(draft.useCount) 次")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            Button("仅复制") { onActivate(true) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("仅复制到剪贴板 (⌘⏎)")

            Button("粘贴") { onActivate(false) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("粘贴到当前应用 (⏎)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

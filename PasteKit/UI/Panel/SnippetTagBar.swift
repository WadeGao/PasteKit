//
//  SnippetTagBar.swift
//  PasteKit
//
//  片段模式下的标签筛选条：胶囊筛选、右键重命名 / 移除、原地重命名输入框。
//

import SwiftUI

struct SnippetTagBar: View {

    @Bindable var model: HistoryModel

    /// 正在原地重命名的标签（标签筛选条里的胶囊会变成输入框）
    @State private var renamingTag: String?
    @State private var renameText: String = ""
    @FocusState private var renameFocused: Bool

    @ViewBuilder
    var body: some View {
        if model.isSnippetsMode, !model.tagCounts.isEmpty {
            VStack(spacing: 0) {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        tagChip(label: "全部", count: model.snippets.count, isActive: model.selectedTag == nil) {
                            model.selectedTag = nil
                        }
                        ForEach(model.tagCounts, id: \.tag) { entry in
                            if renamingTag?.caseInsensitiveCompare(entry.tag) == .orderedSame {
                                renameField
                            } else {
                                let isActive = model.selectedTag?.caseInsensitiveCompare(entry.tag) == .orderedSame
                                tagChip(label: "#\(entry.tag)", count: entry.count, isActive: isActive) {
                                    model.selectedTag = isActive ? nil : entry.tag
                                }
                                .contextMenu {
                                    Button("重命名标签…") { beginRename(entry.tag) }
                                    Button("从所有片段移除", role: .destructive) {
                                        model.removeTag(entry.tag)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: 30)
            }
            .transition(.opacity)
        }
    }

    /// 原地重命名：胶囊变成输入框，⏎ 提交、⎋ 取消、Tab 补全成已有标签
    private var renameField: some View {
        HStack(spacing: 4) {
            Text("#")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("", text: $renameText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .labelsHidden()
                .frame(width: 84)
                .focused($renameFocused)
                .task {
                    // 等右键菜单收起来再抢焦点，否则焦点会被菜单带走
                    try? await Task.sleep(for: .milliseconds(60))
                    guard renamingTag != nil else { return }
                    renameFocused = true
                }
                .onSubmit { commitRename() }
                .onKeyPress(.escape) {
                    cancelRename()
                    return .handled
                }
                .onKeyPress(.tab) {
                    completeRename()
                    return .handled
                }

            if let hint = mergeHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1)
        )
        // 焦点离开（含按 ⎋ 结束编辑）就放弃这次重命名，不会留一个孤儿输入框
        .onChange(of: renameFocused) { _, focused in
            if !focused { cancelRename() }
        }
    }

    /// 新名字撞上已有标签时，提前告诉用户两个标签会被合并
    private var mergeHint: String? {
        guard let current = renamingTag else { return nil }
        let name = Snippet.cleanTag(renameText)
        guard !name.isEmpty,
              name.caseInsensitiveCompare(current) != .orderedSame,
              let existing = model.existingTag(matching: name) else { return nil }
        return "合并到 #\(existing)"
    }

    private func beginRename(_ tag: String) {
        renamingTag = tag
        renameText = tag
        // 焦点由输入框自己的 .task 延后抢，避免和右键菜单的收起抢同一个 responder
    }

    private func cancelRename() {
        renamingTag = nil
        renameText = ""
        renameFocused = false
    }

    private func commitRename() {
        guard let tag = renamingTag else { return }
        model.renameTag(tag, to: renameText)
        cancelRename()
    }

    /// Tab 补全成标签池里前缀匹配的第一个标签，方便把相似标签并到一起
    private func completeRename() {
        let name = Snippet.cleanTag(renameText).lowercased()
        guard !name.isEmpty else { return }
        let current = renamingTag?.lowercased()
        guard let hit = model.allTags.first(where: {
            $0.lowercased() != current && $0.lowercased().hasPrefix(name)
        }) else { return }
        renameText = hit
    }

    private func tagChip(label: String, count: Int, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption.weight(isActive ? .semibold : .medium))
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.7)
            }
            .foregroundStyle(isActive ? Color.white : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? Color.accentColor : Color.primary.opacity(0.07))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(isActive ? "取消标签筛选" : "只看 \(label)，右键可重命名")
    }
}

//
//  SnippetRowView.swift
//  PasteKit
//
//  片段列表单行。
//

import SwiftUI

struct SnippetRowView: View {

    let snippet: Snippet
    let index: Int
    let isSelected: Bool

    var onSelect: () -> Void
    var onActivate: () -> Void
    var onCopyOnly: () -> Void
    var onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(0.06))
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: "bookmark.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                )

            VStack(alignment: .leading, spacing: 2.5) {
                Text(snippet.displayTitle)
                    .font(.body.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(snippet.previewText)
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                        .lineLimit(1)

                    // 标签最多展示两个，其余折叠成 +n
                    let tags = snippet.normalizedTags
                    ForEach(tags.prefix(2), id: \.self) { tag in
                        StatusPill(
                            title: "#\(tag)",
                            tint: .accentColor,
                            onInvertedBackground: isSelected
                        )
                    }
                    if tags.count > 2 {
                        Text("+\(tags.count - 2)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }

            RowShortcutBadge(index: index, isSelected: isSelected, isHovering: hovering)
        }
        .padding(.horizontal, 8)
        .frame(height: Metric.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Metric.rowCorner, style: .continuous)
                .fill(Color.rowFill(isSelected: isSelected, hovering: hovering))
        }
        .contentShape(RoundedRectangle(cornerRadius: Metric.rowCorner, style: .continuous))
        .onTapGesture { onSelect() }
        .simultaneousGesture(TapGesture(count: 2).onEnded { onActivate() })
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("粘贴") { onActivate() }
            Button("仅复制到剪贴板") { onCopyOnly() }
            Divider()
            Button("删除", role: .destructive) { onDelete() }
        }
    }
}

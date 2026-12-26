//
//  HistoryRowView.swift
//  PasteKit
//
//  历史列表单行：类型图标 / 缩略图、标题、来源与时间、快捷键提示与右键菜单。
//

import SwiftUI
import AppKit

struct HistoryRowView: View {

    let item: ClipboardItem
    let index: Int
    let isSelected: Bool
    let store: HistoryStore

    var onSelect: () -> Void
    var onActivate: () -> Void
    var onCopyOnly: () -> Void
    var onActivatePlainText: (() -> Void)?
    var onActivateRichText: (() -> Void)?
    var onActivateOriginal: (() -> Void)?
    var onExtractOCR: (() -> Void)?
    var onTogglePin: () -> Void
    var onDelete: () -> Void
    var onOpenLink: () -> Void

    @State private var hovering = false

    var body: some View {
        rowContent
            .contentShape(RoundedRectangle(cornerRadius: Metric.rowCorner, style: .continuous))
            // 单击只选中（右侧看预览），双击才粘贴；⏎ 与双击等效。
            .onTapGesture(count: 1) {
                onSelect()
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    onActivate()
                }
            )
            .onHover { hovering = $0 }
            .help("\(item.metaText)\n双击粘贴 · ⏎ 粘贴")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
            .accessibilityAction(named: Text("仅复制")) { onCopyOnly() }
            .accessibilityAction(named: Text(item.isPinned ? "取消置顶" : "置顶")) { onTogglePin() }
            .accessibilityAction(named: Text("删除")) { onDelete() }
            .contextMenu {
                Button("粘贴") { onActivate() }
                if let onActivatePlainText {
                    Button("粘贴为纯文本") { onActivatePlainText() }
                }
                if let onActivateRichText {
                    Button("粘贴（保留格式）") { onActivateRichText() }
                }
                Button("仅复制到剪贴板") { onCopyOnly() }
                if let onActivateOriginal {
                    Button("粘贴消毒前的原文") { onActivateOriginal() }
                }
                if let onExtractOCR {
                    Divider()
                    Button("提取文字并粘贴") { onExtractOCR() }
                }
                if item.kind == .link {
                    Divider()
                    Button("在浏览器中打开") { onOpenLink() }
                }
                Divider()
                Button(item.isPinned ? "取消置顶" : "置顶") { onTogglePin() }
                Button("删除", role: .destructive) { onDelete() }
            }
    }

    private var rowContent: some View {
        HStack(spacing: 10) {
            leading

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    titleView
                        .font(.body.weight(isSelected ? .medium : .regular))
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.orange)
                            .rotationEffect(.degrees(45))
                    }
                }

                HStack(spacing: 4) {
                    sourceLabel

                    Text(RelativeTime.string(from: item.updatedAt))
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                        .lineLimit(1)

                    if let detail = detailText {
                        Text("·")
                            .font(.subheadline)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.6) : Color.secondary.opacity(0.6))
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }

                    if item.isSanitized {
                        StatusPill(
                            title: "已消毒",
                            symbol: "checkmark.shield.fill",
                            tint: .green,
                            onInvertedBackground: isSelected
                        )
                    }

                    if item.hasOCRText {
                        StatusPill(
                            title: "有文字",
                            symbol: "text.viewfinder",
                            tint: .accentColor,
                            onInvertedBackground: isSelected
                        )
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
    }

    /// 列表行只标出「显示的不是全文」；字数、行数留给详情区，免得和时间挤在同一层
    private var detailText: String? {
        store.isTruncated(item) ? "长文本" : nil
    }

    /// 来源应用：有图标就只画图标，名字放进 tooltip。
    /// 应用名往往很长（「Visual Studio Code」），排在一行里会把时间挤没。
    @ViewBuilder
    private var sourceLabel: some View {
        if let icon = AppIconCache.icon(for: item.sourceBundle) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 14, height: 14)
                .opacity(isSelected ? 0.95 : 0.9)
                .help(item.sourceApp ?? "")
        } else if let source = item.sourceApp, !source.isEmpty {
            Text(source)
                .font(.subheadline)
                .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var titleView: some View {
        if let parts = item.linkParts {
            HStack(spacing: 0) {
                Text(parts.host)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .fixedSize(horizontal: true, vertical: false)
                Text(parts.rest)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else if item.kind == .image, let ocr = item.ocrSummary {
            // 图片如果有 OCR 文字，直接用识别结果当标题，比「图片」有用得多
            Text(ocr)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .truncationMode(.tail)
        } else {
            Text(item.displayTitle)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .truncationMode(item.kind == .text ? .tail : .middle)
        }
    }

    @ViewBuilder
    private var leading: some View {
        if item.kind == .image {
            ThumbnailView(
                url: store.blobStore.displayFileURL(for: item),
                size: 28,
                cornerRadius: 6,
                isSelected: isSelected
            )
        } else {
            GlyphTile(symbol: item.kind.symbolName, isSelected: isSelected, size: 28)
        }
    }
}

/// 列表行尾的 ⌘1–9 快速粘贴角标（历史行与片段行共用）
struct RowShortcutBadge: View {

    let index: Int
    let isSelected: Bool
    let isHovering: Bool

    var body: some View {
        if index < 9 {
            Text("⌘\(index + 1)")
                .font(.system(.caption, design: .rounded, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(
                    isSelected
                        ? Color.white.opacity(0.88)
                        : (isHovering ? Color.secondary : Color.secondary.opacity(0.55))
                )
                .fixedSize()
        }
    }
}

extension Color {
    /// 列表行的选中 / 悬停底色
    static func rowFill(isSelected: Bool, hovering: Bool) -> Color {
        if isSelected { return .accentColor }
        if hovering { return .primary.opacity(0.055) }
        return .clear
    }
}

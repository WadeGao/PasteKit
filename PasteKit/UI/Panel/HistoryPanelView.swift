//
//  HistoryPanelView.swift
//  PasteKit
//
//  macOS 原生悬浮面板，两种形态共用同一份视图树：
//  · 宽版：左列表 + 右富预览（URL 消毒前后对照）
//  · 窄版：单栏紧凑列表，适合键盘流与窄屏
//  面向高频搜索用户，全部使用 SwiftUI 原生组件与语义样式。
//

import SwiftUI
import AppKit

struct HistoryPanelView: View {

    @Bindable var model: HistoryModel
    @Bindable var layout: PanelLayoutStore
    let searchReference: SearchFieldReference
    let store: HistoryStore

    var onActivate: (ClipboardItem, Bool) -> Void
    var onTogglePin: (ClipboardItem) -> Void
    var onDelete: (ClipboardItem) -> Void
    var onOpenLink: (ClipboardItem) -> Void
    var onOpenSettings: () -> Void
    var onActivateOriginal: ((ClipboardItem) -> Void)? = nil
    var onActivatePlainText: ((ClipboardItem) -> Void)? = nil
    var onActivateRichText: ((ClipboardItem) -> Void)? = nil
    var onToggleInspector: () -> Void = {}
    var onCopyText: (String) -> Void = { _ in }

    // 片段
    var onActivateSnippet: (Snippet, Bool) -> Void = { _, _ in }
    var onSaveSnippet: (Snippet) -> Void = { _ in }
    var onCreateSnippet: () -> Void = {}
    var onDeleteSnippet: (Snippet) -> Void = { _ in }

    // 图片 OCR 与暂停
    var onExtractOCR: ((ClipboardItem) -> Void)? = nil
    var onTogglePause: () -> Void = {}

    @Bindable private var prefs = Preferences.shared
    @Bindable private var policy = CapturePolicy.shared

    private var showsInspector: Bool { layout.showsInspector }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            filterBar
            SnippetTagBar(model: model)
            Divider()
            mainBody
            if model.showsPastePermissionNotice {
                permissionNotice
            }
            Divider()
            footer
        }
        .frame(width: layout.panelSize.width, height: layout.panelSize.height)
        .background {
            VisualEffectBackground(material: .popover)
        }
        .clipShape(RoundedRectangle(cornerRadius: Metric.panelCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metric.panelCorner, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.75)
        }
        .scaleEffect(model.isVisible ? 1 : 0.985, anchor: .top)
        .animation(.spring(response: 0.22, dampingFraction: 0.9), value: model.isVisible)
        .onChange(of: model.filter) { _, newValue in
            if !newValue.isSnippets { model.selectedTag = nil }
            syncSelection()
        }
        .onChange(of: model.query) { _, _ in
            syncSelection()
        }
        .onChange(of: model.selectedTag) { _, _ in
            syncSelection()
        }
    }

    /// 筛选或搜索变化后，保证选中项仍落在可见列表里
    private func syncSelection() {
        if model.isSnippetsMode {
            let list = model.filteredSnippets
            guard !list.isEmpty else { model.selectedSnippetID = nil; return }
            if model.selectedSnippet == nil {
                model.selectedSnippetID = list.first?.id
            }
            return
        }

        let list = model.filtered
        guard !list.isEmpty else {
            model.selectedID = nil
            return
        }
        if model.selectedItem == nil {
            model.select(index: 0)
        }
    }

    // MARK: - 顶部搜索栏

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(model.query.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))

            PanelSearchField(
                text: $model.query,
                reference: searchReference,
                placeholder: model.isSnippetsMode
                    ? PanelSearchField.snippetPlaceholder
                    : PanelSearchField.historyPlaceholder
            )
            .frame(height: 22)

            if !model.query.isEmpty {
                if showsInspector {
                    Text("\(model.filtered.count) 条匹配")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .transition(.opacity)
            }

            Button(action: onToggleInspector) {
                Image(systemName: "sidebar.right")
                    .font(.callout)
                    .foregroundStyle(showsInspector ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(showsInspector ? "收起预览，切换到紧凑列表 (⌘⇧I)" : "展开预览面板 (⌘⇧I)")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("打开设置 (⌘,)")
        }
        .padding(.horizontal, 14)
        .frame(height: Metric.headerHeight)
        .animation(.easeOut(duration: 0.12), value: model.query.isEmpty)
    }

    // MARK: - 分类筛选条

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("类型筛选", selection: $model.filter) {
                ForEach(HistoryFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: showsInspector ? 340 : .infinity)

            if showsInspector {
                Spacer(minLength: 8)

                if model.isSnippetsMode {
                    Button {
                        onCreateSnippet()
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("新建片段 (⌘N)")
                } else {
                    Text(filterSummaryText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Metric.filterHeight)
    }

    private var filterSummaryText: String {
        if model.filter == .all {
            if model.query.isEmpty {
                return "共 \(model.items.count) 条"
            }
            return "匹配 \(model.filtered.count) / \(model.items.count)"
        }
        return "\(model.filter.title) \(model.filtered.count) 条"
    }

    // MARK: - 主内容区（主从双栏）

    @ViewBuilder
    private var mainBody: some View {
        if model.isSnippetsMode {
            snippetBody
        } else {
            let list = model.filtered
            if list.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showsInspector {
                HStack(spacing: 0) {
                    listPane(list: list)
                        .frame(width: Metric.listPaneWidth)

                    Divider()

                    detailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            } else {
                listPane(list: list)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: 片段模式

    @ViewBuilder
    private var snippetBody: some View {
        let list = model.filteredSnippets
        if list.isEmpty {
            ContentUnavailableView {
                Label(model.query.isEmpty ? "还没有片段" : "没有匹配的片段", systemImage: "bookmark")
            } description: {
                Text(model.query.isEmpty
                     ? "把邮箱、发票抬头、常用 SQL 或 Prompt 模板存成片段，随时一键粘贴。"
                     : "试试换个关键词。")
            } actions: {
                if model.query.isEmpty {
                    Button("新建片段") { onCreateSnippet() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("清除搜索") { model.query = "" }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if showsInspector {
            HStack(spacing: 0) {
                snippetListPane(list: list)
                    .frame(width: Metric.listPaneWidth)

                Divider()

                snippetDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        } else {
            snippetListPane(list: list)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func snippetListPane(list: [Snippet]) -> some View {
        scrollingList(selection: model.selectedSnippetID) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, snippet in
                // 分组名变化时插一条小标题
                if index == 0 || list[index - 1].trimmedGroup != snippet.trimmedGroup {
                    if !snippet.trimmedGroup.isEmpty {
                        sectionTitle(snippet.trimmedGroup, symbol: "folder")
                            .padding(.top, index == 0 ? 0 : 6)
                    }
                }

                SnippetRowView(
                    snippet: snippet,
                    index: index,
                    isSelected: model.selectedSnippetID == snippet.id,
                    onSelect: { model.selectSnippet(id: snippet.id) },
                    onActivate: { onActivateSnippet(snippet, false) },
                    onCopyOnly: { onActivateSnippet(snippet, true) },
                    onDelete: { onDeleteSnippet(snippet) }
                )
                .id(snippet.id)
            }
        }
    }

    @ViewBuilder
    private var snippetDetailPane: some View {
        if let snippet = model.selectedSnippet {
            SnippetEditorPane(
                snippet: snippet,
                suggestions: model.allTags,
                onSave: onSaveSnippet,
                onActivate: { onActivateSnippet(snippet, $0) },
                onDelete: { onDeleteSnippet(snippet) }
            )
            .id(snippet.id)
        } else {
            ContentUnavailableView(
                "选择一个片段",
                systemImage: "bookmark"
            )
        }
    }

    private func listPane(list: [ClipboardItem]) -> some View {
        scrollingList(selection: model.selectedID) {
            let hasMixedPinState = (list.first?.isPinned == true) && (list.last?.isPinned == false)
            ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                if hasMixedPinState && index == 0 {
                    sectionTitle("置顶", symbol: "pin")
                } else if hasMixedPinState && index > 0 && !item.isPinned && list[index - 1].isPinned {
                    sectionTitle("最近记录", symbol: "clock")
                        .padding(.top, 4)
                }

                HistoryRowView(
                    item: item,
                    index: index,
                    isSelected: model.selectedID == item.id,
                    store: store,
                    onSelect: { model.select(id: item.id) },
                    onActivate: { onActivate(item, false) },
                    onCopyOnly: { onActivate(item, true) },
                    onActivatePlainText: item.isTextLike ? { activatePlainText(item) } : nil,
                    onActivateRichText: item.isTextLike ? { activateRichText(item) } : nil,
                    onActivateOriginal: item.isSanitized && item.rawBody != nil
                        ? { activateOriginal(item) }
                        : nil,
                    onExtractOCR: item.kind == .image ? { extractOCR(item) } : nil,
                    onTogglePin: { onTogglePin(item) },
                    onDelete: { onDelete(item) },
                    onOpenLink: { onOpenLink(item) }
                )
                .id(item.id)
            }
        }
    }

    /// 纵向列表骨架：选中项变化时自动滚动到可见位置
    private func scrollingList<ID: Hashable, Content: View>(
        selection: ID?,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    content()
                }
                .padding(.horizontal, Metric.contentInset)
                .padding(.vertical, 6)
            }
            .onChange(of: selection) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
            }
        }
    }

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 1)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let item = model.selectedItem {
            DetailPreviewPane(
                item: item,
                query: model.query,
                store: store,
                sanitizerRules: prefs.sanitizerRules,
                isOCRInProgress: model.ocrPendingIDs.contains(item.id),
                onActivate: { copyOnly in onActivate(item, copyOnly) },
                onActivatePlainText: { activatePlainText(item) },
                onActivateOriginal: { activateOriginal(item) },
                onTogglePin: { onTogglePin(item) },
                onDelete: { onDelete(item) },
                onOpenLink: { onOpenLink(item) },
                onExtractOCR: { extractOCR(item) },
                onCopyText: onCopyText
            )
        } else {
            ContentUnavailableView(
                "选择一条记录查看详情",
                systemImage: "sidebar.right"
            )
        }
    }

    // 未注入专用回调时退回默认粘贴，避免每个调用点都写一遍兜底闭包
    private func activatePlainText(_ item: ClipboardItem) {
        if let onActivatePlainText {
            onActivatePlainText(item)
        } else {
            onActivate(item, false)
        }
    }

    private func activateRichText(_ item: ClipboardItem) {
        if let onActivateRichText {
            onActivateRichText(item)
        } else {
            onActivate(item, false)
        }
    }

    private func activateOriginal(_ item: ClipboardItem) {
        if let onActivateOriginal {
            onActivateOriginal(item)
        } else {
            onActivate(item, false)
        }
    }

    private func extractOCR(_ item: ClipboardItem) {
        onExtractOCR?(item)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.items.isEmpty && model.query.isEmpty && model.filter == .all {
            ContentUnavailableView {
                Label("暂无剪贴板记录", systemImage: "doc.on.clipboard")
            } description: {
                Text("复制任何内容后自动出现在这里")
            }
        } else if !model.query.isEmpty {
            ContentUnavailableView {
                Label("未找到「\(model.query)」", systemImage: "magnifyingglass")
            } description: {
                Text(model.filter == .all ? "试试更短的关键词，或搜索来源应用名称。" : "当前仅在「\(model.filter.title)」分类下搜索。")
            } actions: {
                HStack(spacing: 8) {
                    Button("清除搜索") {
                        model.query = ""
                    }
                    .buttonStyle(.bordered)
                    if model.filter != .all {
                        Button("在全部中搜索") {
                            model.filter = .all
                            model.select(index: 0)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        } else {
            ContentUnavailableView {
                Label("暂无\(model.filter.title)记录", systemImage: model.filter.kind?.symbolName ?? "tray")
            } description: {
                Text("切换至「全部」或复制新的\(model.filter.title)内容。")
            } actions: {
                Button("查看全部") {
                    model.filter = .all
                    model.select(index: 0)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - 缺少辅助功能权限时的说明

    private var permissionNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)

            Text("已复制。授予辅助功能权限后，才能直接粘贴到当前应用。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 6)

            Button("去授权") {
                AccessibilityService.openSettingsPane()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                model.showsPastePermissionNotice = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("知道了")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.09))
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - 底部状态与快捷键提示
    private var footer: some View {
        HStack(spacing: 10) {
            if policy.isPaused {
                Button(action: onTogglePause) {
                    // 每秒刷新一次，倒计时才会真的走
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                            Text(pauseLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                                .monospacedDigit()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("记录已暂停，点击恢复")
            } else {
                Button(action: onTogglePause) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(prefs.sanitizeLinks ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(prefs.sanitizeLinks ? "链接自动消毒中" : "链接消毒已暂停")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击暂停记录 5 分钟（无痕模式）")
            }

            if model.ocrInProgress > 0 {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.6)
                        .frame(width: 10, height: 10)
                    Text("识别图片文字…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }

            // 列表为空时 ⏎ 无事可做，不必提示
            if !model.canAutoPaste, prefs.pasteAutomatically, !model.isSnippetsMode,
               showsInspector, !model.showsPastePermissionNotice, !model.filtered.isEmpty {
                // 没有辅助功能权限时 ⏎ 只能复制，这里说明原因并直接送到设置页
                Button {
                    AccessibilityService.openSettingsPane()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "hand.raised.fill")
                            .font(.caption)
                        Text("⏎ 仅复制")
                            .font(.caption)
                    }
                    .foregroundStyle(.orange)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("未授予辅助功能权限，⏎ 只会复制到剪贴板。点此前往设置授权。")
            }

            Spacer(minLength: 8)

            if model.isSnippetsMode {
                shortcutHint(keys: ["⏎"], label: "粘贴片段")
                shortcutHint(keys: ["⌘N"], label: "新建")
            } else {
                shortcutHint(keys: ["↑", "↓"], label: "选择")
                shortcutHint(keys: ["⏎"], label: "粘贴")
            }
            shortcutHint(keys: ["⎋"], label: "关闭")
        }
        .padding(.horizontal, 14)
        .frame(height: Metric.footerHeight)
        .animation(.easeOut(duration: 0.15), value: model.ocrInProgress)
    }

    private var pauseLabel: String {
        if let remaining = policy.remainingSeconds {
            return "记录已暂停 \(CapturePolicy.format(remaining))"
        }
        return "记录已暂停"
    }

    private func shortcutHint(keys: [String], label: String) -> some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                KeyCap(label: key)
            }
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

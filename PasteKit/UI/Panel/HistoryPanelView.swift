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
    var onToggleInspector: () -> Void = {}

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

    /// 正在原地重命名的标签（标签筛选条里的胶囊会变成输入框）
    @State private var renamingTag: String?
    @State private var renameText: String = ""
    @FocusState private var renameFocused: Bool

    private var showsInspector: Bool { layout.showsInspector }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            filterBar
            tagBar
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
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(model.query.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))

            PanelSearchField(text: $model.query, reference: searchReference)
                .frame(height: 22)

            if !model.query.isEmpty {
                if showsInspector {
                    Text("\(model.filtered.count) 条匹配")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .transition(.opacity)
            }

            Button(action: onToggleInspector) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(showsInspector ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(showsInspector ? "收起预览，切换到紧凑列表 (⌘⇧I)" : "展开预览面板 (⌘⇧I)")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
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
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("新建片段 (⌘N)")
                } else {
                    Text(filterSummaryText)
                        .font(.system(size: 11))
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
            return model.query.isEmpty
                ? "共 \(model.items.count) 条"
                : "匹配 \(model.filtered.count) / \(model.items.count)"
        }
        return "\(model.filter.title) \(model.filtered.count) 条"
    }

    // MARK: - 标签筛选条（片段模式）

    @ViewBuilder
    private var tagBar: some View {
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
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("", text: $renameText)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .labelsHidden()
                .frame(width: 84)
                .focused($renameFocused)
                .task {
                    // 等右键菜单收起来再抢焦点，否则焦点会被菜单带走
                    try? await Task.sleep(nanoseconds: 60_000_000)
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
                    .font(.system(size: 9.5))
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
        let name = Self.cleanTag(renameText)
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
        let name = Self.cleanTag(renameText).lowercased()
        guard !name.isEmpty else { return }
        let current = renamingTag?.lowercased()
        guard let hit = model.allTags.first(where: {
            $0.lowercased() != current && $0.lowercased().hasPrefix(name)
        }) else { return }
        renameText = hit
    }

    private static func cleanTag(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private func tagChip(label: String, count: Int, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 9.5))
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
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, snippet in
                        // 分组名变化时插一条小标题
                        if index == 0 || list[index - 1].trimmedGroup != snippet.trimmedGroup {
                            if !snippet.trimmedGroup.isEmpty {
                                sectionTitle(snippet.trimmedGroup)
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
                .padding(.horizontal, Metric.contentInset)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selectedSnippetID) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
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
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let hasMixedPinState = (list.first?.isPinned == true) && (list.last?.isPinned == false)
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                        if hasMixedPinState && index == 0 {
                            sectionTitle("置顶")
                        } else if hasMixedPinState && index > 0 && !item.isPinned && list[index - 1].isPinned {
                            sectionTitle("最近记录")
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
                            onActivateOriginal: item.isSanitized && item.rawBody != nil
                                ? { (onActivateOriginal ?? { onActivate($0, false) })(item) }
                                : nil,
                            onTogglePin: { onTogglePin(item) },
                            onDelete: { onDelete(item) },
                            onOpenLink: { onOpenLink(item) }
                        )
                        .id(item.id)
                    }
                }
                .padding(.horizontal, Metric.contentInset)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selectedID) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "folder")
                .font(.system(size: 8.5, weight: .semibold))
            Text(title)
                .font(.system(size: 10, weight: .semibold))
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
                onActivate: { copyOnly in onActivate(item, copyOnly) },
                onActivatePlainText: { (onActivatePlainText ?? { _ in onActivate(item, false) })(item) },
                onActivateOriginal: {
                    (onActivateOriginal ?? { onActivate($0, false) })(item)
                },
                onTogglePin: { onTogglePin(item) },
                onDelete: { onDelete(item) },
                onOpenLink: { onOpenLink(item) },
                onExtractOCR: { (onExtractOCR ?? { _ in })(item) }
            )
        } else {
            ContentUnavailableView(
                "选择一条记录查看详情",
                systemImage: "sidebar.right"
            )
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.items.isEmpty && model.query.isEmpty && model.filter == .all {
            ContentUnavailableView {
                Label("暂无剪贴板记录", systemImage: "doc.on.clipboard")
            } description: {
                VStack(spacing: 10) {
                    Text("复制任何内容后自动出现在这里")
                    HStack(spacing: 4) {
                        ForEach(prefs.hotKey.glyphs, id: \.self) { glyph in
                            KeyCap(label: glyph)
                        }
                        Text("随时呼出面板")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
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
                .font(.system(size: 11))
                .foregroundStyle(.orange)

            Text("已复制。授予辅助功能权限后，才能直接粘贴到当前应用。")
                .font(.system(size: 11))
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
                    .font(.system(size: 9, weight: .semibold))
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
                                .font(.system(size: 10.5, weight: .medium))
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
                            .font(.system(size: 10.5))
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
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }

            if !model.canAutoPaste, prefs.pasteAutomatically, !model.isSnippetsMode,
               showsInspector, !model.showsPastePermissionNotice {
                // 没有辅助功能权限时 ⏎ 只能复制，这里说明原因并直接送到设置页
                Button {
                    AccessibilityService.openSettingsPane()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 9.5))
                        Text("⏎ 仅复制")
                            .font(.system(size: 10.5))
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
                if showsInspector {
                    shortcutHint(keys: ["⇧⏎"], label: "纯文本")
                    shortcutHint(keys: ["⌘⏎"], label: "仅复制")
                }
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
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 左侧列表单行

private struct HistoryRowView: View {

    let item: ClipboardItem
    let index: Int
    let isSelected: Bool
    let store: HistoryStore

    var onSelect: () -> Void
    var onActivate: () -> Void
    var onCopyOnly: () -> Void
    var onActivateOriginal: (() -> Void)?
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
                Button("仅复制到剪贴板") { onCopyOnly() }
                if let onActivateOriginal {
                    Button("粘贴消毒前的原文") { onActivateOriginal() }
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
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.orange)
                            .rotationEffect(.degrees(45))
                    }
                }

                HStack(spacing: 4) {
                    sourceLabel

                    Text(RelativeTime.string(from: item.updatedAt))
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                        .lineLimit(1)

                    if let detail = detailText {
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.6) : Color.secondary.opacity(0.6))
                        Text(detail)
                            .font(.system(size: 11))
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

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? Color.white.opacity(0.88)
                            : (hovering ? Color.secondary : Color.secondary.opacity(0.55))
                    )
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Metric.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Metric.rowCorner, style: .continuous)
                .fill(backgroundFill)
        }
    }

    private var detailText: String? {
        if store.isTruncated(item) { return "长文本" }
        return item.detailText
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
                .font(.system(size: 11))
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

    private var backgroundFill: Color {
        if isSelected { return Color.accentColor }
        if hovering { return Color.primary.opacity(0.055) }
        return .clear
    }

    @ViewBuilder
    private var leading: some View {
        if item.kind == .image {
            ThumbnailView(
                url: store.blobStore.displayURL(for: item),
                size: 28,
                cornerRadius: 6,
                isSelected: isSelected
            )
        } else {
            GlyphTile(symbol: item.kind.symbolName, isSelected: isSelected, size: 28)
        }
    }
}

// MARK: - 右侧富预览检查器

private struct DetailPreviewPane: View {

    let item: ClipboardItem
    let query: String
    let store: HistoryStore
    let sanitizerRules: SanitizerRules

    var onActivate: (Bool) -> Void
    var onActivatePlainText: () -> Void
    var onActivateOriginal: () -> Void
    var onTogglePin: () -> Void
    var onDelete: () -> Void
    var onOpenLink: () -> Void
    var onExtractOCR: () -> Void

    @State private var fullText: String = ""
    @State private var useMonospace: Bool = false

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
        .task(id: item.id) {
            if item.kind == .text, store.isTruncated(item) {
                fullText = store.fullBody(id: item.id) ?? item.body
            } else {
                fullText = item.body
            }
            useMonospace = Self.looksLikeCode(fullText)
        }
    }

    private var inspectorHeader: some View {
        HStack(spacing: 8) {
            Label(item.kind.label, systemImage: item.kind.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            if item.isPinned {
                StatusPill(title: "已置顶", symbol: "pin.fill", tint: .orange)
            }
            if item.isSanitized {
                StatusPill(title: "已消毒", symbol: "checkmark.shield.fill", tint: .green)
            }

            Spacer(minLength: 4)

            if item.kind == .text {
                Button {
                    useMonospace.toggle()
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(useMonospace ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(useMonospace ? "切换为正文字体" : "切换为等宽字体")
            }

            if item.kind == .link {
                Button(action: onOpenLink) {
                    Image(systemName: "safari")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在浏览器中打开")
            }

            if item.kind == .file {
                Button {
                    let urls = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
                    if !urls.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(urls)
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")
            }

            Button(action: onTogglePin) {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11.5))
                    .foregroundStyle(item.isPinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(item.isPinned ? "取消置顶" : "置顶此条记录")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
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
                    rawURL: store.blobStore.rawImageURL(for: item),
                    fallbackURL: store.blobStore.displayURL(for: item),
                    maxHeight: item.hasOCRText ? 150 : 210
                )
                ocrCard
            }
        case .file:
            filePreview
        }
    }

    // MARK: 图片 OCR

    @ViewBuilder
    private var ocrCard: some View {
        if item.hasOCRText, let text = item.ocrText {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("图片里的文字", systemImage: "text.viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    StatusPill(title: "本地识别", tint: .secondary)
                    Spacer()
                    Button("复制文字") {
                        PasteboardWriter.write(text: text)
                        AppEnvironment.shared.monitor.suppressNextChange()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Text(text)
                    .font(.system(size: 12))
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
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text("尚未识别文字")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("提取文字并粘贴") {
                    onExtractOCR()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
        let content = fullText.isEmpty ? item.body : fullText
        return VStack(alignment: .leading, spacing: 10) {
            Text(Self.highlightedString(content, query: query))
                .font(useMonospace
                    ? .system(size: 12, design: .monospaced)
                    : .system(size: 13))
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

            if let embeddedURL = URLSanitizer.extractFirstURL(from: content),
               let check = URLSanitizer.sanitize(embeddedURL, rules: sanitizerRules),
               check.changed {
                HStack(spacing: 8) {
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("文本内含可消毒链接（共 \(check.removedParams.count) 个追踪参数）")
                            .font(.system(size: 11, weight: .medium))
                        Text(check.sanitized)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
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
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.isSanitized ? "消毒后的干净链接" : "链接地址")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开链接", action: onOpenLink)
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }

                Text(Self.highlightedString(item.body, query: query))
                    .font(.system(size: 12.5, design: .monospaced))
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
                sanitizationDiffCard(raw: raw)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: sanitizerRules.enabled ? "checkmark.circle" : "pause.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(sanitizerRules.enabled
                        ? "此链接未命中追踪参数规则，已保持原样。"
                        : "链接自动消毒已关闭，未对此链接进行处理。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
    }

    private func sanitizationDiffCard(raw: String) -> some View {
        let analysis = URLSanitizer.sanitize(raw, rules: sanitizerRules)
        let removedParams = analysis?.removedParams.isEmpty == false
            ? (analysis?.removedParams ?? [])
            : Self.diffQueryParamNames(raw: raw, clean: item.body)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Label("URL 消毒详情", systemImage: "wand.and.stars")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)

                if let rule = analysis?.matchedRule {
                    StatusPill(title: rule, tint: .secondary)
                }

                Spacer()

                Button("粘贴原文 (⌥⏎)", action: onActivateOriginal)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            if !removedParams.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("已移除 \(removedParams.count) 个追踪参数")
                        .font(.system(size: 11))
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
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(raw)
                    .font(.system(size: 11, design: .monospaced))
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

    // MARK: 文件预览

    private var filePreview: some View {
        let urls = item.fileURLs
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(urls.enumerated()), id: \.offset) { _, url in
                let exists = FileManager.default.fileExists(atPath: url.path)
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                HStack(alignment: .top, spacing: 10) {
                    GlyphTile(symbol: isDirectory ? "folder" : "doc", size: 30)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(url.lastPathComponent)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !exists {
                                StatusPill(title: "文件已不存在", tint: .red)
                            }
                        }
                        Text(url.path)
                            .font(.system(size: 11, design: .monospaced))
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
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if item.useCount > 0 {
                    Text("已使用 \(item.useCount) 次")
                        .font(.system(size: 10))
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

    private static func looksLikeCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return true }
        let markers = ["SELECT ", "INSERT ", "UPDATE ", "DELETE ", "npm ", "git ", "curl ", "func ", "struct ", "import ", "=>", "://"]
        return markers.contains { trimmed.localizedCaseInsensitiveContains($0) }
    }

    private static func highlightedString(_ text: String, query: String) -> AttributedString {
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

    private static func diffQueryParamNames(raw: String, clean: String) -> [String] {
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

// MARK: - 片段列表单行

private struct SnippetRowView: View {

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
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                )

            VStack(alignment: .leading, spacing: 2.5) {
                Text(snippet.displayTitle)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(snippet.previewText)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.secondary)
                        .lineLimit(1)

                    if !snippet.trimmedGroup.isEmpty {
                        StatusPill(
                            title: snippet.trimmedGroup,
                            tint: .secondary,
                            onInvertedBackground: isSelected
                        )
                    }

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
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? Color.white.opacity(0.88)
                            : (hovering ? Color.secondary : Color.secondary.opacity(0.55))
                    )
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Metric.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Metric.rowCorner, style: .continuous)
                .fill(backgroundFill)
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

    private var backgroundFill: Color {
        if isSelected { return Color.accentColor }
        if hovering { return Color.primary.opacity(0.055) }
        return .clear
    }
}

// MARK: - 片段编辑器

private struct SnippetEditorPane: View {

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
                try? await Task.sleep(nanoseconds: 450_000_000)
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
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)

            TextField("片段标题", text: $draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .labelsHidden()

            Spacer(minLength: 6)

            Button {
                useMonospace.toggle()
            } label: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(useMonospace ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(useMonospace ? "切换为正文字体" : "切换为等宽字体")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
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
                    .font(.system(size: 11))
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
                    ? .system(size: 12, design: .monospaced)
                    : .system(size: 13))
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
                            .font(.system(size: 13))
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
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if draft.useCount > 0 {
                Text("· 已使用 \(draft.useCount) 次")
                    .font(.system(size: 11))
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

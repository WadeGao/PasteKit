//
//  BuiltinRulesSettingsView.swift
//  PasteKit
//
//  内置规则总览：原生分组 Form + 站点/参数实时检索 + Token 徽标流式展示。
//

import SwiftUI
import AppKit

struct BuiltinRulesSettingsView: View {

    @Bindable private var prefs = Preferences.shared
    @State private var expanded: Set<String> = SnapshotMode.initialExpandedRules
    @State private var statusMessage: String?
    @State private var searchText: String = ""

    private var rulesEnabled: Bool {
        prefs.sanitizeLinks && prefs.sanitizeBuiltinRules
    }

    private var filteredSites: [BuiltinSite] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return BuiltinRules.sites }
        return BuiltinRules.sites.filter { site in
            if site.name.localizedCaseInsensitiveContains(q) { return true }
            if site.domains.contains(where: { $0.localizedCaseInsensitiveContains(q) }) { return true }
            if site.params.contains(where: { $0.localizedCaseInsensitiveContains(q) }) { return true }
            if site.keep.contains(where: { $0.localizedCaseInsensitiveContains(q) }) { return true }
            return false
        }
    }

    var body: some View {
        Form {
            sourceSection
            globalSection
            siteSection
        }
        .formStyle(.grouped)
    }

    // MARK: - 规则来源

    private var sourceSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 6) {
                    StatusPill(
                        title: "v\(BuiltinRules.version) · \(BuiltinRules.updatedAt)",
                        tint: .secondary
                    )
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            } label: {
                Label(
                    BuiltinRules.source.isUserFile ? "用户自定义规则文件" : "App 内置规则",
                    systemImage: BuiltinRules.source.isUserFile ? "doc.text" : "shippingbox"
                )
                Text(BuiltinRules.sourceDescription)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                Button {
                    BuiltinRules.reload()
                    flash("已重新加载")
                } label: {
                    Label("重新加载", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    editRuleFile()
                } label: {
                    Label("编辑规则文件", systemImage: "square.and.pencil")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if BuiltinRules.source.isUserFile {
                    Button {
                        BuiltinRules.removeUserRuleFile()
                        flash("已恢复内置规则")
                    } label: {
                        Label("恢复内置", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()
            }
        } header: {
            Text("规则来源")
        } footer: {
            Text("规则为纯 JSON 格式，修改后点击「重新加载」即可热生效。放置于 ~/Library/Application Support/PasteKit/BuiltinRules.json 的文件优先于内置规则。")
        }
    }

    private func flash(_ message: String) {
        withAnimation(.easeOut(duration: 0.15)) { statusMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeOut(duration: 0.2)) { statusMessage = nil }
        }
    }

    private func editRuleFile() {
        guard let url = BuiltinRules.exportUserRuleFile() else {
            flash("导出失败")
            return
        }
        NSWorkspace.shared.open(url)
        flash("已导出并打开")
    }

    // MARK: - 全局规则

    private var globalSection: some View {
        Section {
            scopeDisclosureRow(
                id: BuiltinRules.globalScopeID,
                title: "全局追踪参数",
                subtitle: "\(BuiltinRules.sortedGlobalParams.count) 个参数 · 对任意网站生效",
                tokens: BuiltinRules.sortedGlobalParams
            )

            scopeDisclosureRow(
                id: BuiltinRules.redirectScopeID,
                title: "跳转链接还原",
                subtitle: "\(BuiltinRules.redirects.count) 条规则 · 还原外链中转包装",
                tokens: BuiltinRules.redirects.map { "\($0.host)\($0.pathPrefix)" }
            )
        } header: {
            Text("全局分组")
        }
    }

    private func scopeDisclosureRow(id: String, title: String, subtitle: String, tokens: [String]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DisclosureGroup(isExpanded: expansionBinding(for: id)) {
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(tokens, id: \.self) { token in
                        TokenChip(text: token)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 2)
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("", isOn: scopeToggleBinding(for: id))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!rulesEnabled)
        }
    }

    // MARK: - 站点规则

    private var siteSection: some View {
        Section {
            TextField(
                "",
                text: $searchText,
                prompt: Text("搜索站点、域名或参数（如 bilibili、utm、asin）")
            )
            .textFieldStyle(.roundedBorder)
            .labelsHidden()

            if filteredSites.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ForEach(filteredSites) { site in
                    siteRow(site)
                }
            }
        } header: {
            HStack {
                Text("站点规则（\(filteredSites.count) / \(BuiltinRules.sites.count) 个站点 · \(BuiltinRules.domainParams.count) 个域名）")
                Spacer()
                if !prefs.disabledBuiltinSites.isEmpty {
                    Button("全部开启") {
                        prefs.disabledBuiltinSites.removeAll()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    private func siteRow(_ site: BuiltinSite) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DisclosureGroup(isExpanded: expansionBinding(for: site.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    tokenGroup(label: "域名", values: site.domains, tint: .secondary)
                    if !site.params.isEmpty {
                        tokenGroup(label: "移除", values: site.params, tint: .red)
                    }
                    if !site.keep.isEmpty {
                        tokenGroup(label: "保留", values: site.keep, tint: .green)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 4)
            } label: {
                HStack(spacing: 8) {
                    Text(site.name)
                        .fontWeight(.medium)
                    Text("\(site.domains.count) 域名 · \(site.params.count) 参数")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("", isOn: scopeToggleBinding(for: site.id))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!rulesEnabled)
        }
    }

    private func tokenGroup(label: String, values: [String], tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)
                .padding(.top, 3)

            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(values, id: \.self) { value in
                    TokenChip(text: value, tint: tint, fillOpacity: 0.08)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 绑定辅助

    private func expansionBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { open in
                withAnimation(.easeOut(duration: 0.16)) {
                    if open { expanded.insert(id) } else { expanded.remove(id) }
                }
            }
        )
    }

    private func scopeToggleBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { prefs.isBuiltinScopeEnabled(id) },
            set: { prefs.setBuiltinScope(id, enabled: $0) }
        )
    }
}

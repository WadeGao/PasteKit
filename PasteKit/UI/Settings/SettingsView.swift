//
//  SettingsView.swift
//  PasteKit
//
//  macOS 原生设置主架构：左侧为系统风格的侧边栏导航，右侧为原生分组表单
//  (.formStyle(.grouped))。窗口可自由缩放，侧栏宽度固定以保持排版稳定。
//

import SwiftUI

enum SettingsSection: Int, CaseIterable, Identifiable {
    case general, privacy, sanitizer, builtinRules, about

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .general: "通用"
        case .privacy: "隐私"
        case .sanitizer: "链接消毒"
        case .builtinRules: "内置规则"
        case .about: "关于"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .privacy: "lock.shield"
        case .sanitizer: "wand.and.stars"
        case .builtinRules: "list.bullet.rectangle"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {

    @State private var section: SettingsSection = SnapshotMode.initialSection

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .frame(
            minWidth: Metric.settingsWidth,
            maxWidth: .infinity,
            minHeight: Metric.settingsHeight,
            maxHeight: .infinity
        )
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 标题区（为交通灯留出高度）
            VStack(alignment: .leading, spacing: 1) {
                Text("PasteKit")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("剪贴板增强")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 44)
            .padding(.bottom, 14)

            VStack(spacing: 2) {
                ForEach(SettingsSection.allCases) { item in
                    SidebarItem(
                        title: item.title,
                        symbol: item.symbol,
                        isSelected: section == item
                    ) {
                        withAnimation(.easeOut(duration: 0.12)) { section = item }
                    }
                }
            }
            .padding(.horizontal, 9)

            Spacer(minLength: 0)

            HStack(spacing: 5) {
                Image(systemName: "lock.shield")
                    .font(.caption)
                Text("\(AppInfo.versionDisplay) · 完全离线")
                    .font(.caption)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(width: Metric.sidebarWidth)
    }

    // MARK: - 详情区

    private var detail: some View {
        VStack(spacing: 0) {
            detailHeader
            Divider()
            detailContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var detailHeader: some View {
        Text(section.title)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 12)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch section {
        case .general:
            GeneralSettingsView()
        case .privacy:
            PrivacySettingsView()
        case .sanitizer:
            SanitizerSettingsView()
        case .builtinRules:
            BuiltinRulesSettingsView()
        case .about:
            AboutSettingsView()
        }
    }
}

// MARK: - 侧栏条目

struct SidebarItem: View {

    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.callout.weight(.medium))
                    .frame(width: 17)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                Text(title)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(backgroundFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var backgroundFill: Color {
        if isSelected { return Color.accentColor }
        if hovering { return Color.primary.opacity(0.06) }
        return .clear
    }
}

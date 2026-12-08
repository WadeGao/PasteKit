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

    var subtitle: String {
        switch self {
        case .general: "快捷键、粘贴行为与本地存储"
        case .privacy: "密码保护、应用黑名单与暂停记录"
        case .sanitizer: "追踪参数清理、自定义域名规则与测试沙盒"
        case .builtinRules: "内置站点规则库与全局参数开关"
        case .about: "快捷键参考与离线隐私说明"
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("剪贴板增强")
                    .font(.system(size: 10.5))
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
                    .font(.system(size: 10))
                Text("v1.0 · 完全离线")
                    .font(.system(size: 10.5))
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(section.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
            Text(section.subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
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
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 17)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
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

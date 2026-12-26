//
//  AboutSettingsView.swift
//  PasteKit
//
//  关于与快捷键参考：原生 macOS 分组 Form。
//

import SwiftUI
import AppKit

struct AboutSettingsView: View {

    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("PasteKit")
                                .font(.title3.weight(.semibold))
                            StatusPill(title: AppInfo.versionDisplay, tint: .secondary)
                        }
                        Text("轻量级 macOS 原生剪贴板历史与 URL 消毒工具")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Label("完全离线运行，不联网、不上传任何剪贴板内容", systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section {
                shortcutRow("呼出 / 收起历史面板", keys: prefs.hotKey.glyphs)
                shortcutRow("展开 / 收起右侧预览", keys: ["⌘", "⇧", "I"])
                shortcutRow("上下选择记录", keys: ["↑", "↓"])
                shortcutRow("粘贴到当前应用", keys: ["⏎"])
                shortcutRow("粘贴为纯文本", keys: ["⇧", "⏎"])
                shortcutRow("仅复制不粘贴", keys: ["⌘", "⏎"])
                shortcutRow("粘贴消毒前的原文", keys: ["⌥", "⏎"])
                shortcutRow("快速粘贴前 9 条", keys: ["⌘", "1–9"])
                shortcutRow("新建片段（片段模式）", keys: ["⌘", "N"])
                shortcutRow("删除选中记录", keys: ["⌫"])
                shortcutRow("关闭面板", keys: ["⎋"])
            } header: {
                Text("快捷键一览")
            } footer: {
                Text("双击记录可直接粘贴；单击仅选中并在右侧预览。")
            }

            Section {
                LabeledContent {
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDirectory])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } label: {
                    Text("本地存储目录")
                    Text("~/Library/Application Support/PasteKit")
                        .font(.system(.subheadline, design: .monospaced))
                        .textSelection(.enabled)
                }
            } header: {
                Text("数据与隐私")
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, keys: [String]) -> some View {
        LabeledContent(title) {
            HStack(spacing: 3) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    KeyCap(label: key)
                }
            }
        }
    }
}

//
//  GeneralSettingsView.swift
//  PasteKit
//
//  通用设置：使用 macOS 原生分组 Form 与 Toggle / Picker / LabeledContent。
//

import SwiftUI
import AppKit

struct GeneralSettingsView: View {

    @Bindable private var prefs = Preferences.shared
    @State private var accessibilityTrusted = AccessibilityService.isTrusted
    @State private var confirmClear = false
    @State private var hotkeyError: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HotkeyRecorderView(combo: $prefs.hotKey) { combo in
                        if !AppEnvironment.shared.registerHotkey(combo) {
                            hotkeyError = "此快捷键已被系统或其他应用占用，请换一个组合键。"
                        } else {
                            hotkeyError = nil
                        }
                    }
                    .frame(width: 120, height: 24)
                } label: {
                    Text("全局快捷键")
                    Text("在任意应用中按下此组合键即可呼出剪贴板面板")
                }

                if let hotkeyError {
                    Label(hotkeyError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("唤起方式")
            }

            Section {
                Toggle(isOn: $prefs.pasteAutomatically) {
                    Text("选中后自动粘贴")
                    Text(accessibilityTrusted
                        ? "自动模拟 ⌘V 将内容粘贴到当前应用光标位置"
                        : "需要「辅助功能」权限才能直接模拟粘贴")
                }

                if !accessibilityTrusted {
                    LabeledContent {
                        Button("前往授权") {
                            AccessibilityService.requestAccess()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } label: {
                        Label("尚未授予辅助功能权限", systemImage: "hand.raised.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Toggle(isOn: $prefs.trackSourceApp) {
                    Text("记录来源应用")
                    Text("在每条剪贴板记录下方标注复制来源 App")
                }

                Toggle("复制时播放提示音", isOn: $prefs.soundOnCapture)

                Toggle(isOn: $prefs.showMenuBarIcon) {
                    Text("在菜单栏显示图标")
                    Text("关闭后仅可通过全局快捷键呼出面板")
                }
                .onChange(of: prefs.showMenuBarIcon) { _, newValue in
                    AppEnvironment.shared.setStatusItemVisible(newValue)
                }

                Toggle("登录时自动启动", isOn: $prefs.launchAtLogin)
                    .onChange(of: prefs.launchAtLogin) { _, newValue in
                        if !LaunchAtLogin.set(newValue) {
                            prefs.launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
            } header: {
                Text("行为")
            }

            Section {
                Picker("最多保留条数", selection: $prefs.historyLimit) {
                    Text("100 条").tag(100)
                    Text("300 条").tag(300)
                    Text("600 条").tag(600)
                    Text("1000 条").tag(1000)
                    Text("2000 条").tag(2000)
                }

                Picker("保留时长", selection: $prefs.retentionDays) {
                    Text("永久").tag(0)
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                }

                LabeledContent {
                    Button("清空历史…", role: .destructive) {
                        confirmClear = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } label: {
                    Text("清空历史记录")
                    Text("删除所有未置顶的记录（置顶项会被保留），此操作不可撤销")
                }
            } header: {
                Text("存储")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            accessibilityTrusted = AccessibilityService.isTrusted
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AccessibilityService.isTrusted
        }
        .confirmationDialog("确定要清空全部非置顶历史记录吗？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                AppEnvironment.shared.model.clearAll(keepPinned: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("置顶的记录会被保留。")
        }
    }
}

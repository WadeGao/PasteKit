//
//  PrivacySettingsView.swift
//  PasteKit
//
//  隐私设置：密码保护、暂停记录、应用黑名单、OCR 开关。
//
//  文案原则：标题能说清的事不再加副标题，只有「看不出来的前置条件或后果」才写一行。
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PrivacySettingsView: View {

    @Bindable private var prefs = Preferences.shared
    @Bindable private var policy = CapturePolicy.shared

    var body: some View {
        Form {
            protectionSection
            blacklistSection
            contentSection
        }
        .formStyle(.grouped)
    }

    // MARK: - 隐私保护

    private var protectionSection: some View {
        Section {
            // 这一项不可关闭，用次要文字而不是带底色的徽标，免得看着像个开关
            LabeledContent {
                Text("始终开启")
                    .foregroundStyle(.secondary)
            } label: {
                Text("忽略密码管理器内容")
            }

            LabeledContent {
                if policy.isPaused {
                    Button("恢复") {
                        policy.resume()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    HStack(spacing: 6) {
                        ForEach([5, 15, 30, 60], id: \.self) { minutes in
                            Button("\(minutes) 分钟") {
                                policy.pause(minutes: Double(minutes))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            } label: {
                if policy.isPaused {
                    Label(
                        "暂停中 \(policy.remainingSeconds.map(CapturePolicy.format) ?? "")",
                        systemImage: "pause.circle.fill"
                    )
                    .foregroundStyle(.orange)
                } else {
                    Text("暂停记录")
                }
            }
        } header: {
            Text("隐私保护")
        }
    }

    // MARK: - 应用黑名单

    private var blacklistSection: some View {
        Section {
            if prefs.blockedAppBundles.isEmpty {
                Text("未屏蔽任何应用")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(prefs.blockedAppBundles, id: \.self) { bundle in
                    HStack(spacing: 8) {
                        if let icon = AppIconCache.icon(for: bundle) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "app.dashed")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Self.displayName(for: bundle))
                                .font(.callout)
                            Text(bundle)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("移除") {
                            prefs.unblockApp(bundleID: bundle)
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    blockCurrentFrontmostApp()
                } label: {
                    Label(blockCurrentTitle, systemImage: "plus.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(AppEnvironment.shared.lastActiveAppBundleID == nil)

                Button {
                    pickApplication()
                } label: {
                    Label("选择应用…", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
        } header: {
            Text("应用黑名单")
        }
    }

    // MARK: - 内容处理

    private var contentSection: some View {
        Section {
            Toggle(isOn: $prefs.ocrEnabled) {
                Text("图片文字识别")
                Text("识别结果可以直接搜索")
            }

            Toggle(isOn: $prefs.preserveRichText) {
                Text("保留富文本格式")
            }
        } header: {
            Text("内容处理")
        }
    }

    // MARK: - 动作

    private var blockCurrentTitle: String {
        guard let bundle = AppEnvironment.shared.lastActiveAppBundleID else {
            return "屏蔽当前应用"
        }
        return "屏蔽 \(Self.displayName(for: bundle))"
    }

    private func blockCurrentFrontmostApp() {
        guard let bundle = AppEnvironment.shared.lastActiveAppBundleID else { return }
        prefs.blockApp(bundleID: bundle)
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "屏蔽"
        panel.message = "选择要屏蔽的应用"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundle = Bundle(url: url)?.bundleIdentifier else { return }
        prefs.blockApp(bundleID: bundle)
    }

    private static func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }
}

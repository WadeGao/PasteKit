//
//  SanitizerSettingsView.swift
//  PasteKit
//
//  链接消毒设置：原生分组表单 + 完整的自定义域名规则（移除与保留例外）+ 即时规则沙盒。
//

import SwiftUI
import AppKit

struct SanitizerSettingsView: View {

    @Bindable private var prefs = Preferences.shared

    @State private var testInput = ""
    @State private var testResult: SanitizeResult?
    @State private var copiedFeedback = false

    var body: some View {
        Form {
            togglesSection
            customRulesSection
            sandboxSection
        }
        .formStyle(.grouped)
        .onChange(of: testInput) { _, _ in runTest() }
        .onChange(of: prefs.userRules) { _, _ in runTest() }
        .onChange(of: prefs.sanitizeLinks) { _, _ in runTest() }
        .onChange(of: prefs.sanitizeBuiltinRules) { _, _ in runTest() }
        .onChange(of: prefs.sanitizeUnwrapRedirects) { _, _ in runTest() }
        .onChange(of: prefs.sanitizeFragment) { _, _ in runTest() }
    }

    // MARK: - 开关

    private var togglesSection: some View {
        Section {
            Toggle(isOn: $prefs.sanitizeLinks) {
                Text("复制链接时自动消毒")
                Text("开启后，带追踪参数的链接在写入历史前就会被自动清理")
            }

            Toggle(isOn: $prefs.rewriteClipboard) {
                Text("直接改写系统剪贴板")
                Text("不经过面板直接 ⌘V 也会粘出干净链接；关闭则仅在历史里保留消毒版本")
            }
            .disabled(!prefs.sanitizeLinks)

            Toggle(isOn: $prefs.sanitizeBuiltinRules) {
                Text("使用内置规则")
                Text("覆盖 \(BuiltinRules.globalParams.count) 个全局参数与 \(BuiltinRules.sites.count) 个常见站点（可在「内置规则」按站点单独关闭）")
            }
            .disabled(!prefs.sanitizeLinks)

            Toggle(isOn: $prefs.sanitizeUnwrapRedirects) {
                Text("展开跳转链接")
                Text("识别 Facebook / Google / 知乎等中转链接并还原真实目标地址")
            }
            .disabled(!prefs.sanitizeLinks)

            Toggle(isOn: $prefs.sanitizeFragment) {
                Text("清理锚点追踪")
                Text("去掉 #:~:text= 等定位追踪片段")
            }
            .disabled(!prefs.sanitizeLinks)
        } header: {
            Text("自动消毒")
        }
    }

    // MARK: - 自定义规则

    private var customRulesSection: some View {
        Section {
            if prefs.userRules.isEmpty {
                Label("还没有自定义规则，内置规则已能处理绝大多数常见站点。", systemImage: "text.badge.plus")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($prefs.userRules) { $rule in
                    ruleRow(rule: $rule)
                }
            }
        } header: {
            HStack {
                Text("自定义域名规则（\(prefs.userRules.count) 条）")
                Spacer()
                Button {
                    addRule()
                } label: {
                    Label("添加规则", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } footer: {
            Text("域名支持子域匹配：填写 example.com 会匹配它本身及所有子域。多个参数请用逗号分隔。")
        }
    }

    private func ruleRow(rule: Binding<UserRule>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                Toggle("", isOn: rule.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .padding(.bottom, 4)
                    .help(rule.wrappedValue.enabled ? "停用此规则" : "启用此规则")

                VStack(alignment: .leading, spacing: 3) {
                    Text("域名")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    TextField("example.com", text: rule.domain)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 158)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("移除的参数（逗号分隔）")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    TextField("utm_source, spm", text: listBinding(for: rule.params))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }

                Button(role: .destructive) {
                    deleteRule(id: rule.wrappedValue.id)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                }
                .buttonStyle(.borderless)
                .padding(.bottom, 4)
                .help("删除规则")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("保留例外（可选）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField("命中内置或全局规则时也强制保留的参数，如 id, page", text: listBinding(for: rule.keep))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
            .padding(.leading, 42)
        }
        .padding(.vertical, 4)
    }

    private func listBinding(for list: Binding<[String]>) -> Binding<String> {
        Binding(
            get: { list.wrappedValue.joined(separator: ", ") },
            set: { newValue in
                list.wrappedValue = newValue
                    .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        )
    }

    private func addRule() {
        withAnimation(.easeOut(duration: 0.15)) {
            prefs.userRules.append(UserRule(domain: "", params: []))
        }
    }

    private func deleteRule(id: UUID) {
        withAnimation(.easeOut(duration: 0.15)) {
            prefs.userRules.removeAll { $0.id == id }
        }
    }

    // MARK: - 规则测试沙盒

    private var sandboxSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    TextField(
                        "",
                        text: $testInput,
                        prompt: Text("粘贴或输入一个链接，立即预览消毒结果")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)

                    if !testInput.isEmpty {
                        Button {
                            testInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("清空")
                    }

                    Button("粘贴") {
                        if let clip = NSPasteboard.general.string(forType: .string) {
                            testInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("示例") {
                        testInput = "https://www.bilibili.com/video/BV1GJ411x7h7?p=1&spm_id_from=333.999&vd_source=abc"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } label: {
                Text("测试链接")
                Text("输入后即时按当前规则消毒，不写入历史记录")
            }

            if let result = testResult {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        if result.changed {
                            Label("已清理 \(result.removedParams.count) 个追踪参数", systemImage: "checkmark.shield.fill")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.green)
                        } else {
                            Label("链接干净，未发现追踪参数", systemImage: "checkmark.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if let rule = result.matchedRule {
                            StatusPill(title: rule, tint: .secondary)
                        }

                        Spacer()

                        if result.changed {
                            Button(copiedFeedback ? "已复制" : "复制结果") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(result.sanitized, forType: .string)
                                AppEnvironment.shared.monitor.suppressNextChange()
                                copiedFeedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedFeedback = false
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    LabeledContent("原始") {
                        Text(result.original)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    LabeledContent("结果") {
                        Text(result.sanitized)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(result.changed ? Color.green : Color.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !result.removedParams.isEmpty {
                        LabeledContent("移除") {
                            FlowLayout(spacing: 5, lineSpacing: 5) {
                                ForEach(Array(result.removedParams.enumerated()), id: \.offset) { _, param in
                                    TokenChip(text: param, tint: .red, fillOpacity: 0.09, strikethrough: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 4)
            } else if !testInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("输入内容不是有效链接，请以 http://、https:// 或 www. 开头。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("试一试（规则沙盒）")
        }
    }

    private func runTest() {
        copiedFeedback = false
        let trimmed = testInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            testResult = nil
            return
        }
        testResult = URLSanitizer.sanitize(trimmed, rules: prefs.sanitizerRules)
    }
}

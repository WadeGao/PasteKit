//
//  PreviewHelperTests.swift
//  PasteKitTests
//
//  标签清理、版本号、搜索框文案、文件预览探测与搜索匹配。
//

import Foundation
import Testing
@testable import PasteKit

@Suite("预览与展示辅助")
struct PreviewHelperTests {

    @Test("标签清理统一去掉空白与 # 前缀")
    func cleanTag() {
        #expect(Snippet.cleanTag("  #工作  ") == "工作")
        #expect(Snippet.cleanTag("##客户 A") == "客户 A")
        #expect(Snippet.cleanTag("   ") == "")
    }

    @Test("版本号从 Bundle 动态读取")
    func version() {
        #expect(!AppInfo.version.isEmpty)
        #expect(AppInfo.versionDisplay == "v\(AppInfo.version)")
    }

    @Test("搜索框在片段模式使用不同 placeholder")
    func placeholders() {
        #expect(PanelSearchField.snippetPlaceholder.contains("片段"))
        #expect(PanelSearchField.historyPlaceholder.contains("历史"))
        #expect(PanelSearchField.snippetPlaceholder != PanelSearchField.historyPlaceholder)
    }

    @Test("文件预览探测存在 / 缺失 / 目录")
    func filePreviewInfo() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PasteKitPreview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let file = base.appendingPathComponent("note.txt")
        try Data("hi".utf8).write(to: file)
        let directory = base.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let missing = base.appendingPathComponent("missing.txt")

        let infos = FilePreviewInfo.load([file, directory, missing])
        #expect(infos.count == 3)
        #expect(infos[0].exists && !infos[0].isDirectory)
        #expect(infos[1].exists && infos[1].isDirectory)
        #expect(!infos[2].exists && !infos[2].isDirectory)
    }

    @Test("搜索匹配正文、来源应用与 OCR 文字")
    func itemMatches() {
        var item = ClipboardItem(kind: .text, body: "Hello SwiftUI")
        #expect(item.matches("swiftui"))

        item.sourceApp = "Safari"
        #expect(item.matches("SAFARI"))

        item.ocrText = "发票金额 1280"
        #expect(item.matches("发票"))

        #expect(!item.matches("nothing"))
    }
}

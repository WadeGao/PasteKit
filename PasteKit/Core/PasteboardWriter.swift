//
//  PasteboardWriter.swift
//  PasteKit
//
//  把一条历史写回剪贴板；可选地在目标应用里触发一次 ⌘V。
//
//  写回时有两种取向：
//  · 纯文本：只写 .string，粘到哪都干净，不会带来源网站的字体和背景色；
//  · 保留格式：若当初存下了 .rtf / .html 原文，一并写回，由目标应用自己挑。
//

import AppKit
import Foundation
import CoreGraphics

enum PasteboardWriter {

    struct Options: Equatable {
        /// 使用消毒前的原始链接
        var original: Bool = false
        /// 只写纯文本，丢弃富文本格式
        var plainText: Bool = false

        static let `default` = Options()
    }

    /// 写回剪贴板。
    @discardableResult
    static func write(_ item: ClipboardItem, store: HistoryStore, options: Options = .default) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.kind {
        case .text, .link:
            // 列表里存的可能是截断后的预览，粘贴时读完整正文
            let text = (options.original ? item.rawBody : nil) ?? store.fullBody(id: item.id) ?? item.body
            guard !text.isEmpty else { return false }

            // 先声明富文本类型，再写纯文本：富文本应用会优先取到格式，
            // 纯文本目标仍然拿得到 .string。
            if !options.plainText,
               let richURL = store.blobStore.richURL(for: item),
               let richKind = item.richType,
               let data = try? Data(contentsOf: richURL) {
                pasteboard.setData(data, forType: richKind.pasteboardType)
            }
            pasteboard.setString(text, forType: .string)

        case .image:
            guard let url = store.blobStore.rawImageURL(for: item),
                  let data = try? Data(contentsOf: url) else { return false }
            pasteboard.setData(data, forType: .png)
            if let image = NSImage(data: data) {
                pasteboard.setData(image.tiffRepresentation, forType: .tiff)
            }

        case .file:
            let urls = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { return false }
            if options.plainText {
                // 纯文本模式下写路径，粘到终端 / 输入框里正好可用
                let paths = urls.map(\.path).joined(separator: "\n")
                pasteboard.setString(paths, forType: .string)
            } else {
                pasteboard.writeObjects(urls as [NSURL])
            }
        }

        return true
    }

    /// 片段总是纯文本，直接写字符串。
    @discardableResult
    static func write(snippet: Snippet) -> Bool {
        guard !snippet.body.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(snippet.body, forType: .string)
        return true
    }

    /// 把 OCR 识别出的文字写进剪贴板
    @discardableResult
    static func write(text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return true
    }

    /// 在后台把内容投递到当前前台应用
    static func deliverToFrontmostApp(delay: TimeInterval = 0.06) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            simulateCommandV()
        }
    }

    private static func simulateCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        source.localEventsSuppressionInterval = 0
        let keyCode: CGKeyCode = 0x09 // V
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

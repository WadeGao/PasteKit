//
//  PasteboardWriter.swift
//  PasteKit
//
//  把一条历史写回剪贴板；可选地在目标应用里触发一次 ⌘V。
//

import AppKit
import Foundation
import CoreGraphics

enum PasteboardWriter {

    /// 写回剪贴板。original 为 true 时使用消毒前的原始内容（针对链接）。
    @discardableResult
    static func write(_ item: ClipboardItem, store: HistoryStore, original: Bool = false) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.kind {
        case .text, .link:
            // 列表里存的可能是截断后的预览，粘贴时读完整正文
            let text = (original ? item.rawBody : nil) ?? store.fullBody(id: item.id) ?? item.body
            guard !text.isEmpty else { return false }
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
            pasteboard.writeObjects(urls as [NSURL])
        }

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

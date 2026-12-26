//
//  PanelSearchField.swift
//  PasteKit
//
//  原生无边框 NSTextField 搜索框：确保悬浮面板唤起时立刻聚焦，
//  并将 ↑ ↓ ⏎ ⎋ 交给面板键盘导航处理。
//

import SwiftUI
import AppKit

final class SearchFieldReference {
    weak var field: NSTextField?
}

struct PanelSearchField: NSViewRepresentable {

    nonisolated static let historyPlaceholder = "搜索历史记录、来源应用或域名…"
    nonisolated static let snippetPlaceholder = "搜索片段标题、正文或标签…"

    @Binding var text: String
    let reference: SearchFieldReference
    var placeholder: String = PanelSearchField.historyPlaceholder

    private static let fontSize: CGFloat = 13.5

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: Self.fontSize, weight: .regular)
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.placeholderAttributedString = Self.attributedPlaceholder(placeholder)
        field.stringValue = text
        reference.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = Self.attributedPlaceholder(placeholder)
        }
        reference.field = field
    }

    private static func attributedPlaceholder(_ string: String) -> NSAttributedString {
        NSAttributedString(
            string: string,
            attributes: [
                .foregroundColor: NSColor.placeholderTextColor,
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
            ]
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)),
                 #selector(NSResponder.moveDown(_:)),
                 #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.cancelOperation(_:)):
                return true
            default:
                return false
            }
        }
    }
}

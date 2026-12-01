//
//  HotkeyRecorderView.swift
//  PasteKit
//
//  快捷键录制控件：点一下开始录制，按下组合键生效，Esc 取消。
//  使用系统语义色，保持与 macOS 原生表单控件一致的外观。
//

import SwiftUI
import AppKit

struct HotkeyRecorderView: NSViewRepresentable {

    @Binding var combo: KeyCombo
    var onCommit: (KeyCombo) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.combo = combo
        view.onCommit = onCommit
        return view
    }

    func updateNSView(_ view: RecorderView, context: Context) {
        view.combo = combo
        view.onCommit = onCommit
    }

    final class RecorderView: NSView {

        var combo: KeyCombo = .default {
            didSet { needsDisplay = true }
        }
        var onCommit: ((KeyCombo) -> Void)?

        private var isRecording = false {
            didSet { needsDisplay = true }
        }
        private var isHovering = false {
            didSet { needsDisplay = true }
        }

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            setup()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setup()
        }

        private func setup() {
            wantsLayer = true
            setAccessibilityRole(.button)
            setAccessibilityLabel("快捷键")
        }

        override var intrinsicContentSize: NSSize {
            NSSize(width: 120, height: 24)
        }

        // MARK: - 交互

        override func mouseDown(with event: NSEvent) {
            if isRecording {
                stopRecording()
            } else {
                window?.makeFirstResponder(self)
                isRecording = true
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow],
                owner: self,
                userInfo: nil
            ))
        }

        override func mouseEntered(with event: NSEvent) { isHovering = true }
        override func mouseExited(with event: NSEvent) { isHovering = false }

        override func keyDown(with event: NSEvent) {
            guard isRecording else { super.keyDown(with: event); return }

            if event.keyCode == 53 { // esc
                stopRecording()
                return
            }

            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let isModifierOnly = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(Int(event.keyCode))

            if isModifierOnly || flags.isEmpty {
                NSSound.beep()
                return
            }

            let newCombo = KeyCombo(keyCode: event.keyCode, rawModifiers: flags.rawValue)
            combo = newCombo
            isRecording = false
            window?.makeFirstResponder(nil)
            onCommit?(newCombo)
        }

        override func resignFirstResponder() -> Bool {
            isRecording = false
            return super.resignFirstResponder()
        }

        private func stopRecording() {
            isRecording = false
            window?.makeFirstResponder(nil)
        }

        // MARK: - 绘制

        override func draw(_ dirtyRect: NSRect) {
            let bounds = self.bounds.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)

            let fillColor: NSColor
            if isRecording {
                fillColor = NSColor.controlAccentColor.withAlphaComponent(0.14)
            } else {
                fillColor = NSColor.labelColor.withAlphaComponent(isHovering ? 0.08 : 0.045)
            }
            fillColor.setFill()
            path.fill()

            let borderColor: NSColor = isRecording
                ? NSColor.controlAccentColor.withAlphaComponent(0.85)
                : NSColor.separatorColor
            borderColor.setStroke()
            path.lineWidth = isRecording ? 1.0 : 0.5
            path.stroke()

            let text = isRecording ? "按下组合键…" : combo.displayString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: isRecording ? NSColor.controlAccentColor : NSColor.labelColor,
            ]
            let size = text.size(withAttributes: attributes)
            let origin = NSPoint(
                x: (self.bounds.width - size.width) / 2,
                y: (self.bounds.height - size.height) / 2
            )
            text.draw(at: origin, withAttributes: attributes)
        }
    }
}

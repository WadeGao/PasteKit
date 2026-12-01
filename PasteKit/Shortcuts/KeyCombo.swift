//
//  KeyCombo.swift
//  PasteKit
//
//  一个按键组合：虚拟键码 + 修饰键。展示用的字符通过当前键盘布局翻译，
//  所以法语 AZERTY 或中文输入法下也能显示正确的按键符号。
//

import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Hashable, Sendable {

    var keyCode: UInt16
    var rawModifiers: UInt

    static let `default` = KeyCombo(keyCode: 9, rawModifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue) // ⇧⌘V

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: rawModifiers)
            .intersection([.command, .shift, .option, .control])
    }

    var isEmpty: Bool { modifiers.isEmpty }

    /// Carbon 的修饰键位
    var carbonModifiers: UInt32 {
        var flags: UInt32 = 0
        if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        if modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if modifiers.contains(.control) { flags |= UInt32(controlKey) }
        return flags
    }

    var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + KeyCodeLabel.label(for: keyCode)
    }

    /// 拆成单个按键符号，方便在 UI 里画成一枚枚键帽
    var glyphs: [String] {
        var result: [String] = []
        if modifiers.contains(.control) { result.append("⌃") }
        if modifiers.contains(.option) { result.append("⌥") }
        if modifiers.contains(.shift) { result.append("⇧") }
        if modifiers.contains(.command) { result.append("⌘") }
        result.append(KeyCodeLabel.label(for: keyCode))
        return result
    }

    // MARK: - 持久化

    static func save(_ combo: KeyCombo, key: String, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(combo) {
            defaults.set(data, forKey: key)
        }
    }

    static func load(key: String, from defaults: UserDefaults) -> KeyCombo? {
        guard let data = defaults.data(forKey: key),
              let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { return nil }
        return combo
    }
}

// MARK: - 键帽字符

enum KeyCodeLabel {

    private static let special: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        115: "↖", 116: "⇞", 119: "↘", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func label(for keyCode: UInt16) -> String {
        if let special = special[keyCode] { return special }
        return translated(keyCode) ?? "键\(keyCode)"
    }

    private static func translated(_ keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue() as Data
        var result: String?
        layoutData.withUnsafeBytes { buffer in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            var deadKeys: UInt32 = 0
            var characters = [UniChar](repeating: 0, count: 8)
            var length = 0
            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeys,
                characters.count,
                &length,
                &characters
            )
            if status == noErr, length > 0 {
                result = String(utf16CodeUnits: characters, count: length).uppercased()
            }
        }
        return result
    }
}

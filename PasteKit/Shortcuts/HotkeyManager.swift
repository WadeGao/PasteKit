//
//  HotkeyManager.swift
//  PasteKit
//
//  用 Carbon 的 RegisterEventHotKey 注册全局快捷键。
//  走的是系统级热键通道，不需要辅助功能权限，也不会被输入法吃掉。
//

import AppKit
import Carbon.HIToolbox

final class HotkeyManager {

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var currentCombo: KeyCombo?

    private let handler: () -> Void

    private static let signature: OSType = 0x504B4954 // 'PKIT'

    init(handler: @escaping () -> Void) {
        self.handler = handler
        installHandler()
    }

    deinit {
        unregister()
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    var combo: KeyCombo? { currentCombo }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.handler()
            return noErr
        }, 1, &spec, pointer, &eventHandler)
    }

    @discardableResult
    func register(_ combo: KeyCombo) -> Bool {
        unregister()
        guard !combo.isEmpty else { return false }

        var ref: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            combo.carbonModifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            NSLog("PasteKit 注册快捷键失败: \(status)")
            return false
        }
        hotKeyRef = ref
        currentCombo = combo
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        currentCombo = nil
    }
}

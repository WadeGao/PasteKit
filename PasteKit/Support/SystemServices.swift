//
//  SystemServices.swift
//  PasteKit
//
//  辅助功能权限、开机自启、路径。
//

import AppKit
@preconcurrency import ApplicationServices
import ServiceManagement

enum AppPaths {

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("PasteKit", isDirectory: true)
    }

    /// 调试日志目录：~/Library/Logs/PasteKit
    static var logDirectory: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("PasteKit", isDirectory: true)
    }
}

enum AccessibilityService {

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 弹出系统的辅助功能授权引导（只弹一次，系统自己会记住）
    static func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    static func openSettingsPane() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}

enum LaunchAtLogin {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("PasteKit 开机自启设置失败: \(error)")
            return false
        }
    }
}

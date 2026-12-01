//
//  PasteKitApp.swift
//  PasteKit
//
//  一个常驻菜单栏的小工具，没有主窗口。
//

import SwiftUI
import AppKit

@main
struct PasteKitApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        DebugLog.write("didFinishLaunching")
        NSApp.setActivationPolicy(.accessory)
        AppEnvironment.shared.start()
        DebugLog.write("environment started")

        SnapshotMode.runIfRequested()

        // 调试用：--appearance light|dark 强制外观，方便核对两套配色
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--appearance"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let name = ProcessInfo.processInfo.arguments[index + 1] == "light" ? NSAppearance.Name.aqua : .darkAqua
            NSApp.appearance = NSAppearance(named: name)
        }

        // 调试用：带 --show-settings 启动时直接打开设置窗口
        if ProcessInfo.processInfo.arguments.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                AppEnvironment.shared.showSettings()
            }
        }

        // 调试/自动化用：带 --show-panel 启动时直接把面板亮出来
        if ProcessInfo.processInfo.arguments.contains("--show-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                DebugLog.write("showing panel")
                AppEnvironment.shared.showPanel()
                DebugLog.write("panel shown")
            }
        }

        // 调试用：模拟点击菜单栏图标，验证贴图标弹出的定位
        if ProcessInfo.processInfo.arguments.contains("--show-panel-anchored") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                AppEnvironment.shared.showPanelFromStatusItem()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.shared.store.collectGarbage()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}

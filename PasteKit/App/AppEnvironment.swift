//
//  AppEnvironment.swift
//  PasteKit
//
//  把各个零件串起来的地方。全局只有一个实例，避免到处传依赖。
//

import AppKit
import SwiftUI

@MainActor
final class AppEnvironment {

    static let shared = AppEnvironment()

    let store: HistoryStore
    let monitor: ClipboardMonitor
    let model: HistoryModel
    let layout = PanelLayoutStore()

    private(set) lazy var panel: HistoryPanelController = {
        let controller = HistoryPanelController(store: store, model: model, layout: layout)
        controller.onOpenSettings = { [weak self] in
            self?.showSettings()
        }
        return controller
    }()

    private(set) lazy var hotkey: HotkeyManager = {
        HotkeyManager { [weak self] in
            self?.togglePanel()
        }
    }()

    private var settingsWindow: SettingsWindowController?
    private var statusItem: NSStatusItem?

    private init() {
        let directory = AppPaths.supportDirectory
        let store: HistoryStore
        do {
            store = try HistoryStore(directory: directory)
        } catch {
            NSLog("PasteKit 数据库打开失败，回退到临时目录: \(error)")
            let fallback = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PasteKit", isDirectory: true)
            store = try! HistoryStore(directory: fallback)
        }
        self.store = store
        self.monitor = ClipboardMonitor()
        self.model = HistoryModel(store: store)

        store.prune(limit: Preferences.shared.historyLimit, retentionDays: Preferences.shared.retentionDays)
        store.collectGarbage()
    }

    // MARK: - 启动

    func start() {
        NSApp.setActivationPolicy(.accessory)
        BuiltinRules.warmUp()

        monitor.onCapture = { [weak self] payload in
            self?.handleCapture(payload)
        }
        monitor.start()

        let registered = registerHotkey(Preferences.shared.hotKey)
        DebugLog.write("hotkey \(Preferences.shared.hotKey.displayString) registered=\(registered)")

        // 快捷键被别的应用占了的话，至少保证菜单栏图标还在，不至于无路可进
        if !registered && !Preferences.shared.showMenuBarIcon {
            Preferences.shared.showMenuBarIcon = true
        }
        if Preferences.shared.showMenuBarIcon {
            installStatusItem()
        }
    }

    private func handleCapture(_ payload: CapturedPayload) {
        DebugLog.write("capture kind=\(payload.kind) sanitized=\(payload.isSanitized) body=\(payload.body.prefix(80))")
        guard let item = store.insert(payload) else { return }
        rewriteClipboardIfNeeded(payload)
        if model.isVisible {
            model.reload()
        }
        if Preferences.shared.soundOnCapture {
            NSSound(named: "Tink")?.play()
        }
        schedulePruneIfNeeded(for: item)
    }

    /// 复制到的是带追踪参数的链接时，直接把系统剪贴板换成干净版本。
    /// 这样即使不打开面板、直接 ⌘V，贴出来的也是消毒后的地址。
    private func rewriteClipboardIfNeeded(_ payload: CapturedPayload) {
        guard payload.kind == .link,
              payload.isSanitized,
              Preferences.shared.rewriteClipboard,
              let raw = payload.rawBody,
              raw != payload.body else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(payload.body, forType: .string)
        monitor.suppressNextChange()
        DebugLog.write("rewrote clipboard -> \(payload.body.prefix(80))")
    }

    /// 裁剪最多一分钟做一次，避免每复制一条就扫一遍全表
    private var lastPrune: Date = .distantPast

    private func schedulePruneIfNeeded(for item: ClipboardItem) {
        let now = Date()
        guard item.kind == .image || now.timeIntervalSince(lastPrune) > 60 else { return }
        lastPrune = now
        store.prune(limit: Preferences.shared.historyLimit, retentionDays: Preferences.shared.retentionDays)
    }

    // MARK: - 快捷键

    @discardableResult
    func registerHotkey(_ combo: KeyCombo) -> Bool {
        hotkey.register(combo)
    }

    // MARK: - 面板

    func togglePanel() {
        panel.toggle()
    }

    func showPanel() {
        panel.show()
    }

    /// 从菜单栏图标唤起：把图标在屏幕坐标系里的位置作为锚点，让面板贴着菜单栏弹出
    func showPanel(anchoredToStatusItem item: NSStatusItem?) {
        if panel.isShowing {
            panel.hide()
        } else {
            panel.show(anchoredTo: statusItemAnchor(for: item))
        }
    }

    /// 调试入口：等价于点一下菜单栏图标
    func showPanelFromStatusItem() {
        showPanel(anchoredToStatusItem: statusItem)
    }

    private func statusItemAnchor(for item: NSStatusItem?) -> NSRect? {
        guard let button = item?.button, let window = button.window else { return nil }
        // 按钮在窗口里的位置 → 屏幕坐标
        let inWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(inWindow)
    }

    // MARK: - 菜单栏

    func setStatusItemVisible(_ visible: Bool) {
        if visible {
            installStatusItem()
        } else if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        // 固定方形长度：不同显示器（含外接屏）菜单栏高度不一致时不会被压扁或裁切
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = MenuBarIcon.make()
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            // 用 mouseDown 而不是 mouseUp：App 未激活时第一次点击不会被系统激活流程吞掉
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.toolTip = "PasteKit · 剪贴板历史"
            button.setAccessibilityLabel("PasteKit")
        }
        statusItem = item

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let window = item.button?.window {
                DebugLog.write("status item frame=\(window.frame) screen=\(String(describing: window.screen?.frame))")
            }
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let isRightClick = NSApp.currentEvent?.type == .rightMouseUp
        if isRightClick {
            showStatusMenu()
        } else {
            // 左键：贴着菜单栏图标弹出 / 收起
            showPanel(anchoredToStatusItem: statusItem)
        }
    }

    private func showStatusMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()

        let open = NSMenuItem(title: "打开历史面板", action: #selector(menuOpenPanel), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let settings = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 PasteKit", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenPanel() { showPanel(anchoredToStatusItem: statusItem) }
    @objc private func menuOpenSettings() { showSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - 设置窗口

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController()
        }
        settingsWindow?.show()
    }
}

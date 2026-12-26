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
    private var workspaceObserver: NSObjectProtocol?

    /// 最近一个非 PasteKit 的前台应用。设置里「屏蔽当前前台应用」用它，
    /// 因为点开设置时前台已经变成了 PasteKit 自己。
    private(set) var lastActiveAppBundleID: String?

    private init() {
        let store = Self.makeStore()
        self.store = store
        self.monitor = ClipboardMonitor()
        self.model = HistoryModel(store: store)
    }

    /// 数据目录不可用时退回临时目录；数据库本身打不开时 SQLiteDatabase 还会回退到内存库，
    /// 全程没有 try! 崩溃点。
    private static func makeStore() -> HistoryStore {
        let support = AppPaths.supportDirectory
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            return HistoryStore(directory: support)
        } catch {
            NSLog("PasteKit 数据目录不可用，回退到临时目录: \(error)")
            let fallback = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PasteKit", isDirectory: true)
            return HistoryStore(directory: fallback)
        }
    }

    // MARK: - 启动

    func start() {
        NSApp.setActivationPolicy(.accessory)
        BuiltinRules.warmUp()

        monitor.onCapture = { [weak self] payload in
            self?.handleCapture(payload)
        }
        // 隐私与消毒配置：黑名单/开关来自设置，暂停状态来自 CapturePolicy
        monitor.configuration = {
            let prefs = Preferences.shared
            return CaptureConfiguration(
                blockedBundleIDs: prefs.blockedAppBundleSet,
                isPaused: CapturePolicy.shared.isPaused,
                trackSourceApp: prefs.trackSourceApp,
                preserveRichText: prefs.preserveRichText,
                sanitizerRules: prefs.sanitizerRules
            )
        }
        monitor.start()

        scheduleStartupMaintenance()

        CapturePolicy.shared.onPauseChanged = { [weak self] in
            self?.refreshStatusItemAppearance()
        }

        trackFrontmostApplications()

        DebugLog.write("accessibility trusted=\(AccessibilityService.isTrusted)")

        let registered = registerHotkey(Preferences.shared.hotKey)
        DebugLog.write("hotkey \(Preferences.shared.hotKey.displayString) registered=\(registered)")

        // 快捷键被别的应用占了的话，至少保证菜单栏图标还在，不至于无路可进
        if !registered && !Preferences.shared.showMenuBarIcon {
            Preferences.shared.showMenuBarIcon = true
        }
        if Preferences.shared.showMenuBarIcon {
            installStatusItem()
        }

        backfillOCRIfNeeded()
    }

    private let imageQueue = DispatchQueue(label: "io.wadegao.pastekit.images", qos: .userInitiated)
    private let maintenanceQueue = DispatchQueue(label: "io.wadegao.pastekit.maintenance", qos: .utility)

    private func handleCapture(_ payload: CapturedPayload) {
        if payload.kind == .image {
            // 图片指纹、转码、缩略图都要解码大图，整段放到后台串行队列
            let store = self.store
            imageQueue.async { [weak self] in
                let item = store.insertImage(payload)
                DispatchQueue.main.async {
                    self?.finishCapture(item, payload: payload)
                }
            }
            return
        }
        finishCapture(store.insert(payload), payload: payload)
    }

    private func finishCapture(_ item: ClipboardItem?, payload: CapturedPayload) {
        guard let item else { return }
        DebugLog.write("capture kind=\(payload.kind) sanitized=\(payload.isSanitized) body=\(payload.body.prefix(80))")
        rewriteClipboardIfNeeded(payload)
        model.applyCaptured(item)
        if Preferences.shared.soundOnCapture {
            NSSound(named: "Tink")?.play()
        }
        schedulePruneIfNeeded(for: item)

        // 图片条目在后台跑一次 OCR，把文字建进索引
        scheduleOCR(for: item)
    }

    /// 启动维护（裁剪 / 扫孤儿文件 / 截断 WAL）放到后台，别拖慢启动
    private func scheduleStartupMaintenance() {
        runMaintenance(full: true)
    }

    /// 后台裁剪；`full` 时顺带扫孤儿文件并截断 WAL
    private func runMaintenance(full: Bool) {
        let store = self.store
        let limit = Preferences.shared.historyLimit
        let days = Preferences.shared.retentionDays
        maintenanceQueue.async { [weak self] in
            store.prune(limit: limit, retentionDays: days)
            if full {
                store.collectGarbage()
                store.compact()
            }
            DispatchQueue.main.async {
                guard let self, self.model.isVisible else { return }
                self.model.reload()
            }
        }
    }

    // MARK: - OCR

    private let ocrQueue = DispatchQueue(label: "io.wadegao.pastekit.ocr", qos: .utility)

    private func scheduleOCR(for item: ClipboardItem) {
        guard Preferences.shared.ocrEnabled,
              item.kind == .image,
              item.ocrText == nil,
              let url = store.blobStore.rawImageURL(for: item) else { return }
        recognize(itemID: item.id, url: url)
    }

    /// 后台跑一次 OCR，完成后回主线程清掉进行中标记并回填文字
    private func recognize(
        itemID: Int64,
        url: URL,
        completion: @escaping @MainActor @Sendable (String?) -> Void = { _ in }
    ) {
        let store = self.store
        model.beginOCR(itemID: itemID)
        ocrQueue.async { [weak self] in
            let text = OCREngine.recognizeText(in: url)
            store.setOCRText(text, for: itemID)
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.finishOCR(itemID: itemID, text: text)
                completion(text)
            }
        }
    }

    /// 启动时补跑历史图片的 OCR（只补最近的一小批，避免开机就满载）
    private func backfillOCRIfNeeded() {
        guard Preferences.shared.ocrEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            for item in self.store.imagesMissingOCR(limit: 8) {
                guard let url = self.store.blobStore.rawImageURL(for: item) else { continue }
                self.recognize(itemID: item.id, url: url)
            }
        }
    }

    /// 图片条目「提取文字并粘贴」：识别完成后直接写剪贴板并投递 ⌘V
    func recognizeAndPaste(itemID: Int64, url: URL) {
        recognize(itemID: itemID, url: url) { [weak self] text in
            guard let self else { return }
            guard let text, !text.isEmpty else {
                // 没识别出文字，给一声轻提示，避免用户以为没反应
                NSSound.beep()
                return
            }
            guard self.copyToPasteboard(text: text) else { return }
            if Preferences.shared.pasteAutomatically {
                // 面板早就收起了，这里直接把文字投递回原来的应用
                PasteboardWriter.deliverToFrontmostApp(
                    bundleID: self.lastActiveAppBundleID,
                    delay: 0.08
                )
            }
        }
    }

    /// 复制到的是带追踪参数的链接时，直接把系统剪贴板换成干净版本。
    /// 这样即使不打开面板、直接 ⌘V，贴出来的也是消毒后的地址。
    private func rewriteClipboardIfNeeded(_ payload: CapturedPayload) {
        guard payload.kind == .link,
              payload.isSanitized,
              Preferences.shared.rewriteClipboard,
              let raw = payload.rawBody,
              raw != payload.body else { return }

        _ = copyToPasteboard(text: payload.body)
        DebugLog.write("rewrote clipboard -> \(payload.body.prefix(80))")
    }

    // MARK: - 剪贴板写入

    /// 所有写入剪贴板的统一出口：写完立刻屏蔽下一次 changeCount，避免又被自己记一遍
    @discardableResult
    func copyToPasteboard(_ item: ClipboardItem, options: PasteboardWriter.Options = .default) -> Bool {
        suppressIfWritten { PasteboardWriter.write(item, store: store, options: options) }
    }

    @discardableResult
    func copyToPasteboard(snippet: Snippet) -> Bool {
        suppressIfWritten { PasteboardWriter.write(snippet: snippet) }
    }

    @discardableResult
    func copyToPasteboard(text: String) -> Bool {
        suppressIfWritten { PasteboardWriter.write(text: text) }
    }

    @discardableResult
    private func suppressIfWritten(_ write: () -> Bool) -> Bool {
        guard write() else { return false }
        monitor.suppressNextChange()
        return true
    }

    /// 裁剪最多一分钟做一次，避免每复制一条就扫一遍全表
    private var lastPrune: Date = .distantPast

    private func schedulePruneIfNeeded(for item: ClipboardItem) {
        let now = Date()
        guard item.kind == .image || now.timeIntervalSince(lastPrune) > 60 else { return }
        lastPrune = now
        runMaintenance(full: false)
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
            button.image = MenuBarIcon.make(paused: CapturePolicy.shared.isPaused)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            // 用 mouseDown 而不是 mouseUp：App 未激活时第一次点击不会被系统激活流程吞掉
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("PasteKit")
        }
        statusItem = item
        refreshStatusItemAppearance()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let window = item.button?.window {
                DebugLog.write("status item frame=\(window.frame) screen=\(String(describing: window.screen?.frame))")
            }
        }
    }

    /// 暂停状态会改变图标透明度与提示文字
    private func refreshStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let paused = CapturePolicy.shared.isPaused
        button.image = MenuBarIcon.make(paused: paused)
        button.toolTip = paused
            ? "PasteKit · 记录已暂停，点击恢复"
            : "PasteKit · 剪贴板历史"
    }

    // MARK: - 暂停记录

    func pauseCapture(minutes: Double) {
        CapturePolicy.shared.pause(minutes: minutes)
        if model.isVisible { model.reload() }
    }

    func resumeCapture() {
        CapturePolicy.shared.resume()
    }

    // MARK: - 前台应用

    /// 记录最近一个非本应用的前台 App，供「屏蔽当前前台应用」使用
    private func trackFrontmostApplications() {
        if let current = NSWorkspace.shared.frontmostApplication {
            recordActiveApp(current)
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                self?.recordActiveApp(app)
            }
        }
    }

    private func recordActiveApp(_ app: NSRunningApplication) {
        // 只要「有 Dock 图标」的普通应用。系统后台进程（UserNotificationCenter、
        // ControlCenter 之类）不该出现在黑名单候选里。
        guard app.activationPolicy == .regular,
              let bundle = app.bundleIdentifier,
              bundle != Bundle.main.bundleIdentifier else { return }
        lastActiveAppBundleID = bundle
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

        // 暂停 / 无痕模式
        let policy = CapturePolicy.shared
        if policy.isPaused {
            let resume = NSMenuItem(title: "恢复记录", action: #selector(menuResumeCapture), keyEquivalent: "")
            resume.target = self
            menu.addItem(resume)
        } else {
            let pauseItem = NSMenuItem(title: "暂停记录", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for minutes in [5.0, 15.0, 30.0, 60.0] {
                let entry = NSMenuItem(
                    title: "\(Int(minutes)) 分钟",
                    action: #selector(menuPauseCapture(_:)),
                    keyEquivalent: ""
                )
                entry.tag = Int(minutes)
                entry.target = self
                submenu.addItem(entry)
            }
            pauseItem.submenu = submenu
            menu.addItem(pauseItem)
        }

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
    @objc private func menuPauseCapture(_ sender: NSMenuItem) { pauseCapture(minutes: Double(sender.tag)) }
    @objc private func menuResumeCapture() { resumeCapture() }

    // MARK: - 设置窗口

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController()
        }
        settingsWindow?.show()
    }
}

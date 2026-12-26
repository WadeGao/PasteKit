//
//  HistoryPanelController.swift
//  PasteKit
//
//  悬浮面板的宿主：无边框、不抢焦点的 NSPanel + 键盘处理。
//  面板只创建一次，反复开关都是同一个对象，避免反复构建视图树。
//

import SwiftUI
import AppKit

final class PasteKitPanel: NSPanel {

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

@MainActor
final class HistoryPanelController: NSObject, NSWindowDelegate {

    private let panel: PasteKitPanel
    private let store: HistoryStore
    let model: HistoryModel
    private let layout: PanelLayoutStore
    private let searchReference = SearchFieldReference()
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var isVisible = false
    private var shownAt: Date = .distantPast

    /// 刚弹出的这段时间内忽略失活事件，避免系统激活抖动把面板收走
    private static let showGuardInterval: TimeInterval = 0.25
    private static let showAnimationDuration: TimeInterval = 0.13
    private static let hideAnimationDuration: TimeInterval = 0.09
    private static let reactivateDelay: TimeInterval = 0.12
    private static let resizeAnimationDuration: TimeInterval = 0.2

    private enum KeyCode {
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let delete: UInt16 = 51
        static let forwardDelete: UInt16 = 117
        static let downArrow: UInt16 = 125
        static let upArrow: UInt16 = 126
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
    }

    var onOpenSettings: (() -> Void)?

    init(store: HistoryStore, model: HistoryModel, layout: PanelLayoutStore) {
        self.store = store
        self.model = model
        self.layout = layout

        let rect = NSRect(origin: .zero, size: layout.panelSize)
        panel = PasteKitPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.isFloatingPanel = true
        panel.level = .floating
        // 自己管"失焦即隐藏"，交给系统的话首次点击会被激活流程打断
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self

        let root = HistoryPanelView(
            model: model,
            layout: layout,
            searchReference: searchReference,
            store: store,
            onActivate: { [weak self] item, copyOnly in
                self?.activate(item, copyOnly: copyOnly, original: false)
            },
            onTogglePin: { [weak self] item in
                self?.model.togglePin(item)
            },
            onDelete: { [weak self] item in
                self?.model.delete(item)
            },
            onOpenLink: { item in
                guard let url = URL(string: item.body) else { return }
                NSWorkspace.shared.open(url)
            },
            onOpenSettings: { [weak self] in
                self?.hide()
                self?.onOpenSettings?()
            },
            onActivateOriginal: { [weak self] item in
                self?.activate(item, copyOnly: false, original: true)
            },
            onActivatePlainText: { [weak self] item in
                self?.activate(item, copyOnly: false, original: false, plainText: true)
            },
            onActivateRichText: { [weak self] item in
                self?.activate(item, copyOnly: false, original: false, preserveFormat: true)
            },
            onToggleInspector: { [weak self] in
                self?.toggleInspector()
            },
            onCopyText: { text in
                AppEnvironment.shared.copyToPasteboard(text: text)
            },
            onActivateSnippet: { [weak self] snippet, copyOnly in
                self?.activate(snippet: snippet, copyOnly: copyOnly)
            },
            onSaveSnippet: { [weak self] snippet in
                self?.model.saveSnippet(snippet)
            },
            onCreateSnippet: { [weak self] in
                self?.model.createSnippet()
            },
            onDeleteSnippet: { [weak self] snippet in
                self?.model.deleteSnippet(snippet)
            },
            onExtractOCR: { [weak self] item in
                self?.extractOCR(for: item)
            },
            onTogglePause: { [weak self] in
                if CapturePolicy.shared.isPaused {
                    self?.resumeCapture()
                } else {
                    self?.pauseCapture(minutes: 5)
                }
            }
        )

        let hosting = NSHostingView(rootView: root)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // 刚弹出的 250ms 内忽略：这段时间的系统激活/失活抖动不该把面板收走
                guard Date().timeIntervalSince(self.shownAt) > Self.showGuardInterval else { return }
                self.markHidden()
            }
        }
    }

    isolated deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    // MARK: - 显示 / 隐藏

    var isShowing: Bool { isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show(anchoredTo anchor: NSRect? = nil) {
        model.prepareForDisplay()
        position(anchor: anchor)
        panel.alphaValue = 0
        model.isVisible = true

        // 先把 App 激活，再上窗口。反过来的话，从"未激活"状态第一次点菜单栏图标，
        // 窗口会在激活完成前被系统收走，表现就是"第一下没反应"。
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()

        installKeyMonitor()
        isVisible = true
        shownAt = Date()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.showAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        focusSearchField()
        DebugLog.write("panel visible=\(panel.isVisible) key=\(panel.isKeyWindow) firstResponder=\(String(describing: panel.firstResponder)) frame=\(panel.frame)")

        // 从"App 未激活"状态第一次点菜单栏图标时，系统激活偶尔不生效。
        // 这里补一次自愈：面板还在，但 App 没激活，就再激活一次并把焦点放回搜索框。
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reactivateDelay) { [weak self] in
            guard let self, self.isVisible, !NSApp.isActive else { return }
            DebugLog.write("re-activate after show")
            NSApp.activate()
            self.panel.makeKeyAndOrderFront(nil)
            self.focusSearchField()
        }
    }

    func hide() {
        guard isVisible else { return }
        removeKeyMonitor()
        isVisible = false
        model.isVisible = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.hideAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.panel.orderOut(nil)
                self?.panel.alphaValue = 1
            }
        })
    }

    /// 兜底：万一 App 激活没成功，didResignActive 就不会来，这里按「不再 key 且 App 已失活」收起面板。
    /// 右键菜单弹出时 App 仍是活跃的，不会误收。
    func windowDidResignKey(_ notification: Notification) {
        guard isVisible else { return }
        guard Date().timeIntervalSince(shownAt) > Self.showGuardInterval else { return }
        guard !NSApp.isActive else { return }
        markHidden()
    }

    private func markHidden() {
        guard isVisible else { return }
        removeKeyMonitor()
        isVisible = false
        model.isVisible = false
        panel.alphaValue = 1
        panel.orderOut(nil)
    }

    private func focusSearchField() {
        guard let field = searchReference.field else {
            DebugLog.write("搜索框还没建好")
            return
        }
        panel.makeFirstResponder(field)

        // 宿主视图要等一次布局才把 NSTextField 挂进窗口，下一轮 runloop 再兜一次
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.panel.firstResponder !== field {
                self.panel.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() {
                editor.selectedRange = NSRange(location: 0, length: 0)
            }
            DebugLog.write("focus -> \(String(describing: self.panel.firstResponder))")
        }
    }

    private func position(anchor: NSRect?) {
        let size = layout.panelSize

        // 锚点所在屏幕优先，其次鼠标所在屏幕，最后主屏
        let screen = anchor.flatMap { rect in
            NSScreen.screens.first { $0.frame.intersects(rect) }
        } ?? NSScreen.screens.first {
            $0.frame.contains(NSEvent.mouseLocation)
        } ?? NSScreen.main

        guard let visibleFrame = screen?.visibleFrame else { return }

        let frame = PanelGeometry.frame(
            panelSize: size,
            anchor: anchor,
            visibleFrame: visibleFrame
        )
        panel.setFrame(frame, display: false)
    }

    /// 在双栏检查器与窄版单栏之间切换：保持视觉锚点不动，平滑改变窗口尺寸。
    private func toggleInspector() {
        layout.toggle()
        resizePanel(animated: true)
    }

    private func resizePanel(animated: Bool) {
        let visibleFrame = (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame
        let target = PanelGeometry.resizedFrame(
            current: panel.frame,
            newSize: layout.panelSize,
            visibleFrame: visibleFrame
        )

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.resizeAnimationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
    }

    // MARK: - 键盘

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    /// 面板里的某个文本框正在编辑（搜索框除外，搜索框里 ↑↓ 仍要能切换列表）
    private var isEditingTextField: Bool {
        guard let responder = panel.firstResponder as? NSTextView else { return false }
        return responder !== searchReference.field?.currentEditor()
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

        // 正在文本框里打字时，除 ⌘ 快捷键外都交给文本框自己处理。
        // 否则在标签框里按 ⏎ 会直接粘贴片段、在片段正文里按 ⌫ 会删掉整个片段。
        if isEditingTextField, !flags.contains(.command) {
            if event.keyCode == KeyCode.escape { // ⎋ 先结束编辑，再按一次才收起面板
                panel.makeFirstResponder(nil)
                focusSearchField()
                return true
            }
            return false
        }

        if let handled = handleNavigationKey(event, flags: flags) {
            return handled
        }

        if flags.contains(.command), let characters = event.charactersIgnoringModifiers {
            return handleCommandKey(characters, flags: flags)
        }

        return false
    }

    /// 处理方向键 / 回车 / 删除 / Esc；返回 nil 表示不是这些键，交给后续判断。
    private func handleNavigationKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool? {
        switch event.keyCode {
        case KeyCode.escape:
            hide()
            return true
        case KeyCode.returnKey, KeyCode.keypadEnter:
            if model.isSnippetsMode {
                guard let snippet = model.selectedSnippet else { return true }
                activate(snippet: snippet, copyOnly: flags.contains(.command))
                return true
            }
            guard let item = model.selectedItem else { return true }
            // ⇧⏎ 纯文本粘贴；⌘⏎ 仅复制；⌥⏎ 原文
            activate(
                item,
                copyOnly: flags.contains(.command),
                original: flags.contains(.option),
                plainText: flags.contains(.shift)
            )
            return true
        case KeyCode.downArrow:
            model.moveSelection(by: 1)
            return true
        case KeyCode.upArrow:
            model.moveSelection(by: -1)
            return true
        case KeyCode.delete, KeyCode.forwardDelete:
            guard model.query.isEmpty else { return false }
            if model.isSnippetsMode {
                guard let snippet = model.selectedSnippet else { return true }
                model.deleteSnippet(snippet)
                return true
            }
            guard let item = model.selectedItem else { return false }
            model.delete(item)
            return true
        case KeyCode.leftArrow, KeyCode.rightArrow:
            return false
        default:
            return nil
        }
    }

    /// 处理 ⌘ 组合键：⌘, 设置、⌘⇧I 切换检查器、⌘N 新建片段、⌘1–9 快速粘贴。
    private func handleCommandKey(_ characters: String, flags: NSEvent.ModifierFlags) -> Bool {
        if characters == "," {
            hide()
            onOpenSettings?()
            return true
        }
        if characters.lowercased() == "i", flags.contains(.shift) {
            toggleInspector()
            return true
        }
        if characters.lowercased() == "n", !flags.contains(.shift) {
            model.filter = .snippets
            model.createSnippet()
            return true
        }
        if let index = Int(characters), (1...9).contains(index) {
            model.select(index: index - 1)
            if model.isSnippetsMode {
                if let snippet = model.selectedSnippet {
                    activate(snippet: snippet, copyOnly: false)
                }
            } else if let item = model.selectedItem {
                activate(item, copyOnly: false, original: false)
            }
            return true
        }
        return false
    }

    // MARK: - 执行

    private func activate(
        _ item: ClipboardItem,
        copyOnly: Bool,
        original: Bool,
        plainText: Bool = false,
        preserveFormat: Bool = false
    ) {
        // 未显式指定时，按「默认纯文本」偏好决定是否保留格式
        let preferPlain = plainText || (!preserveFormat && Preferences.shared.pastePlainTextByDefault)
        let options = PasteboardWriter.Options(original: original, plainText: preferPlain)
        guard AppEnvironment.shared.copyToPasteboard(item, options: options) else { return }
        store.touch(id: item.id)
        finishActivation(copyOnly: copyOnly)
    }

    private func activate(snippet: Snippet, copyOnly: Bool) {
        guard AppEnvironment.shared.copyToPasteboard(snippet: snippet) else { return }
        model.touchSnippet(snippet)
        finishActivation(copyOnly: copyOnly)
    }

    /// 内容已进剪贴板：权限不足时就地提示并保持面板打开，否则收起面板并投递粘贴
    private func finishActivation(copyOnly: Bool) {
        // 没法自动粘贴时不要把面板收起来：否则用户只看到「什么都没发生」。
        // 内容已经在剪贴板里，就地说明一句并给一个直达设置的入口。
        if !copyOnly, Preferences.shared.pasteAutomatically, !AccessibilityService.isTrusted {
            model.canAutoPaste = false
            model.showsPastePermissionNotice = true
            AccessibilityService.requestAccess()
            return
        }

        hide()
        deliverToFrontmostApp(copyOnly: copyOnly)
    }

    /// 面板收起之后，把内容送进刚才那个应用。
    private func deliverToFrontmostApp(copyOnly: Bool) {
        guard !copyOnly, Preferences.shared.pasteAutomatically else { return }
        PasteboardWriter.deliverToFrontmostApp(bundleID: AppEnvironment.shared.lastActiveAppBundleID)
    }

    /// 把图片里的文字识别出来并粘贴
    private func extractOCR(for item: ClipboardItem) {
        guard let url = store.blobStore.rawImageURL(for: item) else { return }
        AppEnvironment.shared.recognizeAndPaste(itemID: item.id, url: url)
        hide()
    }

    private func pauseCapture(minutes: Double) {
        AppEnvironment.shared.pauseCapture(minutes: minutes)
        model.reload()
    }

    private func resumeCapture() {
        AppEnvironment.shared.resumeCapture()
        model.reload()
    }
}

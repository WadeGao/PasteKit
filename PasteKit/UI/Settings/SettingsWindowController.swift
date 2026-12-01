//
//  SettingsWindowController.swift
//  PasteKit
//
//  设置窗口。材质由窗口自己的 NSVisualEffectView 提供（铺满整个窗口，
//  包括标题栏下方），所以 traffic light 那一块不会露出桌面。
//  打开时切成普通 App，Dock 里能看到图标，方便切换窗口找回它。
//

import SwiftUI
import AppKit

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {

    private var previousPolicy: NSApplication.ActivationPolicy = .accessory

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Metric.settingsWidth, height: Metric.settingsHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "PasteKit 设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.minSize = NSSize(width: Metric.settingsWidth, height: 520)

        // 铺满整个窗口的材质：连标题栏那一层也有背景
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        effect.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: SettingsView())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])

        window.contentView = effect
        window.center()
        window.setFrameAutosaveName("PasteKitSettingsWindow")

        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        AppMenu.install()

        // 打开设置时变成普通 App：Dock 里有图标，⌘Tab 也能切回来
        if NSApp.activationPolicy() != .regular {
            previousPolicy = NSApp.activationPolicy()
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // 关掉设置就退回菜单栏 App，Dock 图标消失
        NSApp.setActivationPolicy(previousPolicy)
    }
}

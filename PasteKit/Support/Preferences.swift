//
//  Preferences.swift
//  PasteKit
//
//  应用设置。全部落在 UserDefaults，读写都在主线程，量级极小。
//

import Foundation
import AppKit

@MainActor
@Observable
final class Preferences {

    static let shared = Preferences()

    private let store: UserDefaults

    // MARK: - 常规

    /// 唤起历史面板的全局快捷键
    var hotKey: KeyCombo {
        didSet { KeyCombo.save(hotKey, key: Key.hotKey, to: store) }
    }

    /// 开机自启
    var launchAtLogin: Bool {
        didSet { store.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    /// 选中后自动粘贴到前台应用（需要辅助功能权限）
    var pasteAutomatically: Bool {
        didSet { store.set(pasteAutomatically, forKey: Key.pasteAutomatically) }
    }

    /// 复制内容时播放轻提示音
    var soundOnCapture: Bool {
        didSet { store.set(soundOnCapture, forKey: Key.soundOnCapture) }
    }

    /// 历史记录保留条数上限
    var historyLimit: Int {
        didSet { store.set(historyLimit, forKey: Key.historyLimit) }
    }

    /// 保留天数，0 表示不按时间清理
    var retentionDays: Int {
        didSet { store.set(retentionDays, forKey: Key.retentionDays) }
    }

    /// 记录来源应用
    var trackSourceApp: Bool {
        didSet { store.set(trackSourceApp, forKey: Key.trackSourceApp) }
    }

    /// 菜单栏图标是否显示
    var showMenuBarIcon: Bool {
        didSet { store.set(showMenuBarIcon, forKey: Key.showMenuBarIcon) }
    }

    // MARK: - 隐私

    /// 被屏蔽的来源应用 bundle id。来自这些 App 的复制不会被记录。
    var blockedAppBundles: [String] {
        didSet {
            store.set(blockedAppBundles, forKey: Key.blockedAppBundles)
            blockedAppBundleSet = Set(blockedAppBundles)
        }
    }

    /// 捕获热路径直接读这份 Set，避免每次复制都重建
    private(set) var blockedAppBundleSet: Set<String> = []

    func blockApp(bundleID: String) {
        guard !bundleID.isEmpty, !blockedAppBundles.contains(bundleID) else { return }
        blockedAppBundles.append(bundleID)
    }

    func unblockApp(bundleID: String) {
        blockedAppBundles.removeAll { $0 == bundleID }
    }

    /// 是否保留富文本原文（.rtf / .html），用于「保留格式粘贴」
    var preserveRichText: Bool {
        didSet { store.set(preserveRichText, forKey: Key.preserveRichText) }
    }

    /// 默认纯文本粘贴。开启后 ⏎ 与 ⇧⏎ 都只写纯文本。
    var pastePlainTextByDefault: Bool {
        didSet { store.set(pastePlainTextByDefault, forKey: Key.pastePlainTextByDefault) }
    }

    /// 图片离线 OCR：识别出的文字参与搜索
    var ocrEnabled: Bool {
        didSet { store.set(ocrEnabled, forKey: Key.ocrEnabled) }
    }

    // MARK: - 链接消毒

    /// 总开关
    var sanitizeLinks: Bool {
        didSet {
            store.set(sanitizeLinks, forKey: Key.sanitizeLinks)
            rebuildSanitizerRules()
        }
    }

    /// 复制链接时直接改写系统剪贴板：不经过面板的 ⌘V 也会是干净链接
    var rewriteClipboard: Bool {
        didSet { store.set(rewriteClipboard, forKey: Key.rewriteClipboard) }
    }

    var sanitizeBuiltinRules: Bool {
        didSet {
            store.set(sanitizeBuiltinRules, forKey: Key.sanitizeBuiltin)
            rebuildSanitizerRules()
        }
    }

    var sanitizeUnwrapRedirects: Bool {
        didSet {
            store.set(sanitizeUnwrapRedirects, forKey: Key.sanitizeRedirects)
            rebuildSanitizerRules()
        }
    }

    var sanitizeFragment: Bool {
        didSet {
            store.set(sanitizeFragment, forKey: Key.sanitizeFragment)
            rebuildSanitizerRules()
        }
    }

    /// 被单独关掉的内置分组（站点 id / "global" / "redirects"）
    var disabledBuiltinSites: [String] {
        didSet {
            store.set(disabledBuiltinSites, forKey: Key.disabledBuiltinSites)
            rebuildSanitizerRules()
        }
    }

    func isBuiltinScopeEnabled(_ scopeID: String) -> Bool {
        !disabledBuiltinSites.contains(scopeID)
    }

    func setBuiltinScope(_ scopeID: String, enabled: Bool) {
        if enabled {
            disabledBuiltinSites.removeAll { $0 == scopeID }
        } else if !disabledBuiltinSites.contains(scopeID) {
            disabledBuiltinSites.append(scopeID)
        }
    }

    /// 用户自定义规则
    var userRules: [UserRule] {
        didSet {
            Self.saveRules(userRules, to: store)
            rebuildSanitizerRules()
        }
    }

    private static func saveRules(_ rules: [UserRule], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults.set(data, forKey: Key.userRules)
    }

    private static func loadRules(from defaults: UserDefaults) -> [UserRule] {
        guard let data = defaults.data(forKey: Key.userRules),
              let rules = try? JSONDecoder().decode([UserRule].self, from: data) else { return [] }
        return rules
    }

    /// 供消毒引擎使用的规则快照。缓存起来，捕获与预览热路径不重复构建。
    private(set) var sanitizerRules: SanitizerRules = .default

    private func rebuildSanitizerRules() {
        sanitizerRules = SanitizerRules(
            enabled: sanitizeLinks,
            userRules: userRules,
            builtinEnabled: sanitizeBuiltinRules,
            unwrapRedirects: sanitizeUnwrapRedirects,
            removeFragmentTracking: sanitizeFragment,
            disabledBuiltinSites: Set(disabledBuiltinSites)
        )
    }

    // MARK: - Init

    init(store: UserDefaults = .standard) {
        self.store = store
        let d = store
        hotKey = KeyCombo.load(key: Key.hotKey, from: d) ?? .default
        launchAtLogin = d.object(forKey: Key.launchAtLogin) as? Bool ?? false
        pasteAutomatically = d.object(forKey: Key.pasteAutomatically) as? Bool ?? true
        soundOnCapture = d.object(forKey: Key.soundOnCapture) as? Bool ?? false
        historyLimit = d.object(forKey: Key.historyLimit) as? Int ?? 600
        retentionDays = d.object(forKey: Key.retentionDays) as? Int ?? 0
        trackSourceApp = d.object(forKey: Key.trackSourceApp) as? Bool ?? true
        showMenuBarIcon = d.object(forKey: Key.showMenuBarIcon) as? Bool ?? true
        blockedAppBundles = d.stringArray(forKey: Key.blockedAppBundles) ?? []
        preserveRichText = d.object(forKey: Key.preserveRichText) as? Bool ?? true
        pastePlainTextByDefault = d.object(forKey: Key.pastePlainTextByDefault) as? Bool ?? false
        ocrEnabled = d.object(forKey: Key.ocrEnabled) as? Bool ?? true
        sanitizeLinks = d.object(forKey: Key.sanitizeLinks) as? Bool ?? true
        rewriteClipboard = d.object(forKey: Key.rewriteClipboard) as? Bool ?? true
        sanitizeBuiltinRules = d.object(forKey: Key.sanitizeBuiltin) as? Bool ?? true
        sanitizeUnwrapRedirects = d.object(forKey: Key.sanitizeRedirects) as? Bool ?? true
        sanitizeFragment = d.object(forKey: Key.sanitizeFragment) as? Bool ?? true
        userRules = Self.loadRules(from: d)
        disabledBuiltinSites = d.stringArray(forKey: Key.disabledBuiltinSites) ?? []
        // 属性观察器在 init 里不会触发，派生缓存手动初始化一次
        blockedAppBundleSet = Set(blockedAppBundles)
        rebuildSanitizerRules()
    }

    private enum Key {
        static let hotKey = "hotKey"
        static let launchAtLogin = "launchAtLogin"
        static let pasteAutomatically = "pasteAutomatically"
        static let soundOnCapture = "soundOnCapture"
        static let historyLimit = "historyLimit"
        static let retentionDays = "retentionDays"
        static let trackSourceApp = "trackSourceApp"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let blockedAppBundles = "blockedAppBundles"
        static let preserveRichText = "preserveRichText"
        static let pastePlainTextByDefault = "pastePlainTextByDefault"
        static let ocrEnabled = "ocrEnabled"
        static let sanitizeLinks = "sanitizeLinks"
        static let sanitizeBuiltin = "sanitizeBuiltin"
        static let rewriteClipboard = "rewriteClipboard"
        static let sanitizeRedirects = "sanitizeRedirects"
        static let sanitizeFragment = "sanitizeFragment"
        static let userRules = "sanitizeUserRules"
        static let disabledBuiltinSites = "disabledBuiltinSites"
    }
}

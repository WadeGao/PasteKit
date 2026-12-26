//
//  PreferencesTests.swift
//  PasteKitTests
//
//  偏好缓存与调试日志的惰性求值。
//

import Foundation
import Testing
@testable import PasteKit

@Suite("偏好缓存")
@MainActor
struct PreferencesTests {

    private func makePreferences() -> (Preferences, UserDefaults, String) {
        let name = "PasteKitPrefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (Preferences(store: defaults), defaults, name)
    }

    @Test("黑名单 Set 随增删同步更新")
    func blockedSetFollowsArray() {
        let (prefs, defaults, name) = makePreferences()
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(prefs.blockedAppBundleSet.isEmpty)
        prefs.blockApp(bundleID: "com.example.one")
        #expect(prefs.blockedAppBundleSet == ["com.example.one"])

        prefs.blockApp(bundleID: "com.example.two")
        #expect(prefs.blockedAppBundleSet == ["com.example.one", "com.example.two"])

        prefs.unblockApp(bundleID: "com.example.one")
        #expect(prefs.blockedAppBundleSet == ["com.example.two"])
    }

    @Test("消毒规则快照随开关与规则变化")
    func sanitizerRulesStayInSync() {
        let (prefs, defaults, name) = makePreferences()
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(prefs.sanitizerRules.enabled)
        #expect(prefs.sanitizerRules.userRules.isEmpty)

        prefs.sanitizeLinks = false
        #expect(!prefs.sanitizerRules.enabled)
        prefs.sanitizeLinks = true

        prefs.sanitizeFragment = false
        #expect(!prefs.sanitizerRules.removeFragmentTracking)

        prefs.disabledBuiltinSites = ["amazon"]
        #expect(prefs.sanitizerRules.disabledBuiltinSites == ["amazon"])

        prefs.userRules = [UserRule(domain: "example.com", params: ["utm_source"])]
        #expect(prefs.sanitizerRules.userRules.count == 1)
    }
}

@Suite("调试日志")
struct DebugLogTests {

    @Test("未开启日志时不构造消息")
    func messageIsLazyWhenDisabled() {
        guard !DebugLog.isEnabled else { return }
        var evaluated = false
        DebugLog.write({
            evaluated = true
            return "should not be built"
        }())
        #expect(!evaluated)
    }
}

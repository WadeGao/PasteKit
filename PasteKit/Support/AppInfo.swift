//
//  AppInfo.swift
//  PasteKit
//
//  版本号等展示用信息。从 Bundle 读取，不在界面里写死 v1.0。
//

import Foundation

enum AppInfo {

    static var version: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "1.0" : trimmed
    }

    static var versionDisplay: String { "v\(version)" }
}

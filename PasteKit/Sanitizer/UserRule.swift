//
//  UserRule.swift
//  PasteKit
//
//  Created by wade on 12/2/26.
//

import Foundation

/// 用户自定义的域名规则。
///
/// - `domain` 支持裸域名（`example.com`，同时命中其所有子域）与通配写法（`*.example.com`）。
/// - `params` 是要移除的参数名，比较时大小写不敏感。
/// - `keep` 是例外名单：即使命中内置规则 / 全局规则也会被保留。
struct UserRule: Codable, Identifiable, Sendable, Equatable, Hashable {
    /// 稳定标识，供设置界面编辑使用
    var id: UUID
    /// "example.com" 或 "*.example.com"
    var domain: String
    /// 要移除的参数名（大小写不敏感）
    var params: [String]
    /// 例外：即使在内置规则里也要保留的参数名
    var keep: [String]
    /// 是否启用
    var enabled: Bool
    /// 用户备注，可空
    var note: String

    init(
        id: UUID = UUID(),
        domain: String,
        params: [String],
        keep: [String] = [],
        enabled: Bool = true,
        note: String = ""
    ) {
        self.id = id
        self.domain = domain
        self.params = params
        self.keep = keep
        self.enabled = enabled
        self.note = note
    }

    /// 归一化后的域名：小写、去掉协议 / 路径 / 通配前缀。
    var normalizedDomain: String { UserRule.normalizeDomain(domain) }

    /// 把用户随手输入的域名归一化。
    static func normalizeDomain(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[value.startIndex..<slash])
        }
        while value.hasPrefix("*.") { value.removeFirst(2) }
        while value.hasPrefix(".") { value.removeFirst() }
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// host 是否命中本规则（`example.com` 命中 `a.b.example.com`）。
    func matches(host: String) -> Bool {
        let normalizedHost = UserRule.normalizeDomain(host)
        let target = normalizedDomain
        guard !normalizedHost.isEmpty, !target.isEmpty else { return false }
        return normalizedHost == target || normalizedHost.hasSuffix("." + target)
    }
}

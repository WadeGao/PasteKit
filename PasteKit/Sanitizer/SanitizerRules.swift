//
//  SanitizerRules.swift
//  PasteKit
//
//  Created by wade on 12/2/26.
//

import Foundation

/// URL 消毒的规则集合。
struct SanitizerRules: Sendable, Equatable {
    /// 总开关。关闭时 `URLSanitizer.sanitize` 仍会解析 URL，但返回 changed = false 的原样结果。
    var enabled: Bool
    /// 用户自定义规则
    var userRules: [UserRule]
    /// 是否启用内置规则集
    var builtinEnabled: Bool
    /// 是否展开跳转链接（l.facebook.com/l.php 之类）
    var unwrapRedirects: Bool
    /// 是否清理 `#:~:text=` / `#utm_` 之类的 fragment 追踪
    var removeFragmentTracking: Bool
    /// 被单独关掉的内置分组：站点 id（如 "amazon"）、"global"（全局参数）、"redirects"（跳转还原）
    var disabledBuiltinSites: Set<String>

    init(
        enabled: Bool = true,
        userRules: [UserRule] = [],
        builtinEnabled: Bool = true,
        unwrapRedirects: Bool = true,
        removeFragmentTracking: Bool = true,
        disabledBuiltinSites: Set<String> = []
    ) {
        self.enabled = enabled
        self.userRules = userRules
        self.builtinEnabled = builtinEnabled
        self.unwrapRedirects = unwrapRedirects
        self.removeFragmentTracking = removeFragmentTracking
        self.disabledBuiltinSites = disabledBuiltinSites
    }

    /// 默认规则：全开、无用户规则
    static var `default`: SanitizerRules { SanitizerRules() }

    /// host 命中的用户规则集合（支持 "*.example.com" 通配、裸 "example.com" 也匹配子域）。
    ///
    /// - 多个规则同时命中时 params / keep 取并集，ruleName 取最具体（域名最长）的一条。
    /// - 返回值里的参数名均为小写。
    func userParams(forHost host: String) -> (params: Set<String>, keep: Set<String>, ruleName: String?) {
        let normalizedHost = UserRule.normalizeDomain(host)
        guard !normalizedHost.isEmpty, !userRules.isEmpty else { return ([], [], nil) }

        var params = Set<String>()
        var keep = Set<String>()
        var bestDomain = ""
        var bestLength = -1

        for rule in userRules where rule.enabled {
            let domain = rule.normalizedDomain
            guard !domain.isEmpty else { continue }
            guard normalizedHost == domain || normalizedHost.hasSuffix("." + domain) else { continue }

            params.formUnion(rule.params.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
            keep.formUnion(rule.keep.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })

            if domain.count > bestLength {
                bestLength = domain.count
                bestDomain = domain
            }
        }

        guard bestLength >= 0 else { return ([], [], nil) }
        return (params, keep, "User:" + bestDomain)
    }
}

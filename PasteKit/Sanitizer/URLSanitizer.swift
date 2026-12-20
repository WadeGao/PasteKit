//
//  URLSanitizer.swift
//  PasteKit
//

import Foundation

// MARK: - 消毒结果

struct SanitizeResult: Sendable, Equatable {
    /// 消毒后的 URL 字符串
    var sanitized: String
    /// 原始字符串
    var original: String
    /// 是否真的发生了变化
    var changed: Bool
    /// 被移除的参数名（去重、稳定顺序：按首次出现位置）
    var removedParams: [String]
    /// 命中的规则名，例如 "Builtin:Amazon" / "User:example.com"；没命中为 nil
    var matchedRule: String?
}

// MARK: - URL 消毒器

/// 纯字符串级的 URL 消毒器。
///
/// 设计约束：
/// - 只用 Foundation 做字符串处理，不经过 `URLComponents`（它会解码 / 重排 query）。
/// - 只删除命中规则的参数与跳转包装，路径、其余参数的顺序和值一律原样保留。
/// - 参数名比较大小写不敏感。
/// - 全程没有正则，规则集在 `BuiltinRules` 里一次性构建，热路径只做哈希查找。
enum URLSanitizer {

    /// 跳转链接最多展开层数（防止死循环）
    private static let maxRedirectDepth = 3

    /// 单个 URL 的字节上限，避免异常输入拖慢主线程
    private static let maxByteCount = 8192

    // MARK: - 公开入口

    /// 是否像是一个可以被消毒的链接（http/https，或裸域名 www.xxx.com/path 且带路径/查询）
    static func looksLikeURL(_ text: String) -> Bool {
        parse(text) != nil
    }

    /// 主入口。不是链接时返回 nil。
    ///
    /// `rules.enabled == false` 时返回 changed = false 的原样结果（仍然解析，用于展示）。
    static func sanitize(_ text: String, rules: SanitizerRules) -> SanitizeResult? {
        sanitize(text, rules: rules, depth: 0)
    }

    /// 从任意文本里抽取链接（用于"复制的是一段带链接的文字"场景），没有则 nil
    static func extractFirstURL(from text: String) -> String? {
        guard !text.isEmpty else { return nil }

        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let hit = text.range(of: "http", options: [.caseInsensitive], range: searchStart..<text.endIndex) {
            if let token = urlToken(in: text, from: hit.lowerBound), parse(token) != nil {
                return token
            }
            searchStart = text.index(after: hit.lowerBound)
        }

        // 兜底：裸域名（www.xxx.com/path?query）
        for piece in text.split(whereSeparator: { $0.isWhitespace }) {
            let token = trimmingTrailingPunctuation(String(piece))
            if !token.isEmpty, parse(token) != nil { return token }
        }
        return nil
    }

    // MARK: - 核心

    private static func sanitize(_ text: String, rules: SanitizerRules, depth: Int) -> SanitizeResult? {
        guard let url = parse(text) else { return nil }

        // 总开关关闭：解析但不改动
        guard rules.enabled else {
            return SanitizeResult(
                sanitized: url.text,
                original: text,
                changed: false,
                removedParams: [],
                matchedRule: nil
            )
        }

        if let result = unwrapRedirect(text: text, url: url, rules: rules, depth: depth) {
            return result
        }

        let merged = mergeRules(for: url, rules: rules)
        let userHit = merged.userHit

        var removed: [String] = []
        var seen = Set<String>()

        var newQuery = url.query
        if let query = url.query, !query.isEmpty {
            newQuery = filterQuery(
                query,
                remove: merged.removals,
                keep: merged.keeps,
                prefixes: merged.prefixes,
                removed: &removed,
                seen: &seen
            )
        }

        var newFragment = url.fragment
        if rules.removeFragmentTracking, let fragment = url.fragment, !fragment.isEmpty {
            newFragment = filterFragment(
                fragment,
                remove: merged.removals,
                keep: merged.keeps,
                prefixes: merged.prefixes,
                removed: &removed,
                seen: &seen
            )
        }

        let matchedRule = matchedRuleName(
            removed: removed,
            userHit: userHit,
            builtinHit: merged.builtinHit,
            rules: rules
        )

        let output = reassemble(url, query: newQuery, fragment: newFragment)
        return SanitizeResult(
            sanitized: output,
            original: text,
            changed: output != url.text,
            removedParams: removed,
            matchedRule: matchedRule
        )
    }

    /// 跳转链接展开：命中包装规则且目标能继续消毒时返回结果，否则 nil 走普通流程。
    private static func unwrapRedirect(
        text: String,
        url: ParsedURL,
        rules: SanitizerRules,
        depth: Int
    ) -> SanitizeResult? {
        guard rules.unwrapRedirects, depth < maxRedirectDepth,
              !rules.disabledBuiltinSites.contains(BuiltinRules.redirectScopeID),
              let redirect = BuiltinRules.redirectMatch(host: url.hostLowercased, path: url.path),
              let rawTarget = queryValue(named: redirect.targetParam, in: url.query),
              let decoded = percentDecoded(rawTarget),
              let inner = sanitize(decoded, rules: rules, depth: depth + 1) else { return nil }
        return SanitizeResult(
            sanitized: inner.sanitized,
            original: text,
            changed: inner.sanitized != url.text,
            removedParams: inner.removedParams,
            matchedRule: "Redirect:" + redirect.host
        )
    }

    private struct MergedRules {
        var removals: Set<String>
        var keeps: Set<String>
        var prefixes: [String]
        var builtinHit: BuiltinRules.Match?
        var userHit: (params: Set<String>, keep: Set<String>, ruleName: String?)
    }

    /// 合并用户规则与内置规则：参数取并集，保留项也取并集。
    private static func mergeRules(for url: ParsedURL, rules: SanitizerRules) -> MergedRules {
        let userHit = rules.userParams(forHost: url.hostLowercased)
        var removals = userHit.params
        var keeps = userHit.keep
        var builtinHit: BuiltinRules.Match?

        let globalDisabled = rules.disabledBuiltinSites.contains(BuiltinRules.globalScopeID)
        if rules.builtinEnabled {
            if let hit = BuiltinRules.match(host: url.hostLowercased),
               !rules.disabledBuiltinSites.contains(hit.siteID) {
                builtinHit = hit
                removals.formUnion(hit.params)
                keeps.formUnion(hit.keep)
            }
            if !globalDisabled {
                removals.formUnion(BuiltinRules.globalParams)
            }
        }
        // 前缀族（utm_* / hsa_* …）属于「全局追踪参数」这一组，跟着它一起开关
        let prefixes = (rules.builtinEnabled && !globalDisabled) ? BuiltinRules.prefixFamilies : []
        return MergedRules(
            removals: removals,
            keeps: keeps,
            prefixes: prefixes,
            builtinHit: builtinHit,
            userHit: userHit
        )
    }

    /// 命中的规则名（用户规则 > 内置域名规则 > 内置全局规则）。
    private static func matchedRuleName(
        removed: [String],
        userHit: (params: Set<String>, keep: Set<String>, ruleName: String?),
        builtinHit: BuiltinRules.Match?,
        rules: SanitizerRules
    ) -> String? {
        guard !removed.isEmpty else { return nil }
        let names = Set(removed.map { $0.lowercased() })
        if let ruleName = userHit.ruleName, !names.isDisjoint(with: userHit.params) {
            return ruleName
        }
        if let hit = builtinHit, !names.isDisjoint(with: hit.params) {
            return "Builtin:" + hit.displayName
        }
        if rules.builtinEnabled {
            return "Builtin:Global"
        }
        return nil
    }

    /// 字符串级重组：不做任何 percent-encoding / 解码。
    private static func reassemble(_ url: ParsedURL, query: String?, fragment: String?) -> String {
        var output = ""
        output.reserveCapacity(url.text.utf8.count + 8)
        output += url.scheme ?? "https"
        output += "://"
        if let userinfo = url.userinfo {
            output += userinfo
            output += "@"
        }
        output += url.host
        if let port = url.port, !port.isEmpty {
            output += ":"
            output += port
        }
        output += url.path
        if let query, !query.isEmpty {
            output += "?"
            output += query
        }
        if let fragment, !fragment.isEmpty {
            output += "#"
            output += fragment
        }
        return output
    }

    // MARK: - query / fragment 过滤

    /// 逐个参数扫描 query：命中规则的整段丢弃，其余原样保留（含空段，保证无命中时逐字不变）。
    private static func filterQuery(
        _ query: String,
        remove: Set<String>,
        keep: Set<String>,
        prefixes: [String],
        removed: inout [String],
        seen: inout Set<String>
    ) -> String {
        guard !query.isEmpty else { return query }

        var pieces: [String] = []
        pieces.reserveCapacity(8)

        var index = query.startIndex
        while true {
            let end = query[index...].firstIndex(of: "&") ?? query.endIndex
            let segment = query[index..<end]

            if segment.isEmpty {
                pieces.append("")
            } else {
                let name = parameterName(segment)
                if isTracking(name, remove: remove, keep: keep, prefixes: prefixes) {
                    let key = name.lowercased()
                    if seen.insert(key).inserted { removed.append(name) }
                } else {
                    pieces.append(String(segment))
                }
            }

            if end == query.endIndex { break }
            index = query.index(after: end)
        }

        let joined = pieces.joined(separator: "&")
        // 只剩分隔符时视为空 query（"?" 会被一并去掉）
        if joined.allSatisfy({ $0 == "&" }) { return "" }
        return joined
    }

    /// 清理 fragment：`:~:text=` 文本片段指令与 `#utm_source=...` 这类参数化片段。
    private static func filterFragment(
        _ fragment: String,
        remove: Set<String>,
        keep: Set<String>,
        prefixes: [String],
        removed: inout [String],
        seen: inout Set<String>
    ) -> String? {
        var value = fragment

        // 文本片段指令：保留它前面的锚点
        if let directive = value.range(of: ":~:text=") {
            var head = String(value[value.startIndex..<directive.lowerBound])
            while head.hasSuffix("&") { head.removeLast() }
            value = head
        }
        if value.isEmpty { return nil }

        // 参数化片段：#utm_source=x&foo=1
        if value.contains("=") {
            let filtered = filterQuery(
                value,
                remove: remove,
                keep: keep,
                prefixes: prefixes,
                removed: &removed,
                seen: &seen
            )
            return filtered.isEmpty ? nil : filtered
        }

        return value
    }

    /// 取参数名（第一个 "=" 之前的部分；没有 "=" 时整段就是参数名）。
    private static func parameterName(_ segment: Substring) -> String {
        guard let equals = segment.firstIndex(of: "=") else { return String(segment) }
        return String(segment[segment.startIndex..<equals])
    }

    private static func isTracking(
        _ name: String,
        remove: Set<String>,
        keep: Set<String>,
        prefixes: [String]
    ) -> Bool {
        guard !name.isEmpty else { return false }
        let lowered = name.lowercased()

        // keep 例外优先级最高（用户例外 + 内置域名保留名单）
        if keep.contains(lowered) { return false }
        if remove.contains(lowered) { return true }
        if !prefixes.isEmpty {
            for prefix in prefixes where lowered.hasPrefix(prefix) { return true }
        }
        return false
    }

    // MARK: - 跳转链接辅助

    private static func queryValue(named name: String, in query: String?) -> String? {
        guard let query, !query.isEmpty else { return nil }
        let target = name.lowercased()

        var index = query.startIndex
        while true {
            let end = query[index...].firstIndex(of: "&") ?? query.endIndex
            let segment = query[index..<end]

            if let equals = segment.firstIndex(of: "=") {
                let key = String(segment[segment.startIndex..<equals])
                if key.lowercased() == target {
                    return String(segment[segment.index(after: equals)...])
                }
            } else if segment.lowercased() == target {
                return ""
            }

            if end == query.endIndex { break }
            index = query.index(after: end)
        }
        return nil
    }

    private static func percentDecoded(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        guard value.contains("%") else { return value }
        return value.removingPercentEncoding ?? value
    }

    // MARK: - 解析

    /// 拆解后的 URL（字符串级，不做任何规范化）。
    private struct ParsedURL {
        /// 去掉首尾空白后的原始串
        var text: String
        /// 输入里的 scheme（"http" / "https" / 大小写变体）；裸域名时为 nil
        var scheme: String?
        var userinfo: String?
        /// 原样保留大小写的 host
        var host: String
        var port: String?
        var path: String
        var query: String?
        var fragment: String?

        var hostLowercased: String { host.lowercased() }
    }

    private static func parse(_ text: String) -> ParsedURL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 中间带空白的一律不是纯链接（"看这个 https://a.com/x 很好" 交给 extractFirstURL 处理）
        guard !trimmed.contains(where: { $0.isWhitespace }) else { return nil }

        let bytes = Array(trimmed.utf8)
        guard bytes.count <= maxByteCount else { return nil }

        guard let (scheme, cursor) = parseScheme(bytes) else { return nil }
        guard cursor < bytes.count else { return nil }

        // authority 结束位置（'/' '?' '#'）
        var authorityEnd = bytes.count
        var index = cursor
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x2F || byte == 0x3F || byte == 0x23 {
                authorityEnd = index
                break
            }
            index += 1
        }
        guard authorityEnd > cursor else { return nil }

        let authority = String(decoding: bytes[cursor..<authorityEnd], as: UTF8.self)
        guard let authorityParts = parseAuthority(authority, scheme: scheme) else { return nil }

        let tail = parsePathQueryFragment(bytes, from: authorityEnd)
        let path = tail.path
        let query = tail.query
        let fragment = tail.fragment

        // 裸域名：host 必须像域名，且带路径或查询
        if scheme == nil {
            guard isDomainLike(authorityParts.host) else { return nil }
            guard !path.isEmpty || query != nil else { return nil }
        }

        return ParsedURL(
            text: trimmed,
            scheme: scheme,
            userinfo: authorityParts.userinfo,
            host: authorityParts.host,
            port: authorityParts.port,
            path: path,
            query: query,
            fragment: fragment
        )
    }

    /// 解析 scheme 前缀并返回（scheme, 之后的位置）；没有 scheme 时返回 (nil, 0)。
    private static func parseScheme(_ bytes: [UInt8]) -> (String?, Int)? {
        guard let separator = firstIndex(of: [0x3A, 0x2F, 0x2F], in: bytes, from: 0),
              isValidScheme(bytes, upTo: separator) else { return (nil, 0) }
        let name = String(decoding: bytes[0..<separator], as: UTF8.self)
        let lowered = name.lowercased()
        guard lowered == "http" || lowered == "https" else { return nil }
        return (name, separator + 3)
    }

    /// 解析 authority 中的 userinfo / host / port。
    private static func parseAuthority(
        _ authority: String,
        scheme: String?
    ) -> (userinfo: String?, host: String, port: String?)? {
        var userinfo: String?
        var hostPort = authority
        if let at = authority.lastIndex(of: "@") {
            // 裸域名不接受 userinfo，避免把 "user@host/path" 误判成链接
            guard scheme != nil else { return nil }
            userinfo = String(authority[authority.startIndex..<at])
            hostPort = String(authority[authority.index(after: at)...])
        }
        guard !hostPort.isEmpty else { return nil }

        var host = hostPort
        var port: String?
        if hostPort.hasPrefix("[") {
            guard let close = hostPort.firstIndex(of: "]") else { return nil }
            host = String(hostPort[hostPort.startIndex...close])
            let rest = hostPort[hostPort.index(after: close)...]
            if rest.isEmpty {
                port = nil
            } else if rest.hasPrefix(":") {
                port = String(rest.dropFirst())
            } else {
                return nil
            }
        } else if let colon = hostPort.lastIndex(of: ":") {
            host = String(hostPort[hostPort.startIndex..<colon])
            port = String(hostPort[hostPort.index(after: colon)...])
            if host.contains(":") { return nil }  // 未加方括号的 IPv6
        }

        guard !host.isEmpty else { return nil }
        guard !host.contains("@"), !host.contains(" "), !host.contains("\t") else { return nil }
        if let port, !port.isEmpty, !port.allSatisfy({ $0.isASCII && $0.isNumber }) { return nil }
        return (userinfo, host, port)
    }

    private static func parsePathQueryFragment(
        _ bytes: [UInt8],
        from authorityEnd: Int
    ) -> (path: String, query: String?, fragment: String?) {
        var path = ""
        var query: String?
        var fragment: String?
        var index = authorityEnd

        if index < bytes.count, bytes[index] == 0x2F {
            let start = index
            while index < bytes.count, bytes[index] != 0x3F, bytes[index] != 0x23 { index += 1 }
            path = String(decoding: bytes[start..<index], as: UTF8.self)
        }
        if index < bytes.count, bytes[index] == 0x3F {
            index += 1
            let start = index
            while index < bytes.count, bytes[index] != 0x23 { index += 1 }
            query = String(decoding: bytes[start..<index], as: UTF8.self)
        }
        if index < bytes.count, bytes[index] == 0x23 {
            index += 1
            fragment = String(decoding: bytes[index..<bytes.count], as: UTF8.self)
        }
        return (path, query, fragment)
    }

    private static func isValidScheme(_ bytes: [UInt8], upTo end: Int) -> Bool {
        guard end > 0, end <= 16 else { return false }
        guard isASCIIAlpha(bytes[0]) else { return false }
        var index = 1
        while index < end {
            let byte = bytes[index]
            let ok = isASCIIAlpha(byte) || (byte >= 0x30 && byte <= 0x39) || byte == 0x2B || byte == 0x2D || byte == 0x2E
            if !ok { return false }
            index += 1
        }
        return true
    }

    private static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }

    /// 常见文件后缀，避免把 "image.png?size=2" 之类的文本当成域名
    private static let fileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "pdf", "zip", "rar", "7z", "tar", "gz",
        "txt", "csv", "json", "xml", "html", "htm", "css", "js", "ts", "swift", "md",
        "mp3", "mp4", "mov", "avi", "mkv", "wav", "dmg", "exe", "pkg", "doc", "docx",
        "xls", "xlsx", "ppt", "pptx", "pages", "key", "numbers",
    ]

    private static func isDomainLike(_ host: String) -> Bool {
        guard host.count >= 4, host.count <= 253 else { return false }

        var labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.last?.isEmpty == true { labels.removeLast() }
        guard labels.count >= 2 else { return false }

        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return false }
            for scalar in label.unicodeScalars {
                let value = scalar.value
                let isAlnum = (value >= 0x30 && value <= 0x39)
                    || (value >= 0x41 && value <= 0x5A)
                    || (value >= 0x61 && value <= 0x7A)
                if !isAlnum && value != 0x2D { return false }
            }
            if label.first == "-" || label.last == "-" { return false }
        }

        guard let tld = labels.last else { return false }
        guard tld.count >= 2, tld.count <= 24 else { return false }
        guard tld.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) && $0.isASCII }) else { return false }
        if fileExtensions.contains(tld.lowercased()) { return false }
        return true
    }

    private static func firstIndex(of pattern: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
        guard !pattern.isEmpty, bytes.count >= pattern.count else { return nil }
        let last = bytes.count - pattern.count
        var index = max(0, start)
        while index <= last {
            var matched = true
            var offset = 0
            while offset < pattern.count {
                if bytes[index + offset] != pattern[offset] {
                    matched = false
                    break
                }
                offset += 1
            }
            if matched { return index }
            index += 1
        }
        return nil
    }

    // MARK: - 文本抽取辅助

    /// 遇到这些字符就认为 URL 结束
    private static let terminators: Set<Character> = [
        " ", "\n", "\t", "\r", "\"", "'", "<", ">", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}",
        "\u{FF08}", "\u{FF09}", "\u{3010}", "\u{3011}", "\u{300A}", "\u{300B}",
        "\u{FF0C}", "\u{3002}", "\u{3001}", "\u{FF1B}", "\u{FF1A}", "\u{FF01}", "\u{FF1F}", "|", "\\",
    ]

    /// 结尾需要去掉的标点（英文句号、右括号等）
    private static let trailingPunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", ")", "]", "}", ">", "\"", "'",
        "\u{2026}", "\u{3002}", "\u{FF0C}", "\u{3001}", "\u{FF1B}", "\u{FF1A}", "\u{FF01}", "\u{FF1F}",
        "\u{FF09}", "\u{3011}", "\u{300B}",
    ]

    private static func urlToken(in text: String, from start: String.Index) -> String? {
        var end = start
        while end < text.endIndex, !terminators.contains(text[end]) {
            end = text.index(after: end)
        }
        guard end > start else { return nil }
        let token = trimmingTrailingPunctuation(String(text[start..<end]))
        return token.isEmpty ? nil : token
    }

    private static func trimmingTrailingPunctuation(_ value: String) -> String {
        var result = value
        while let last = result.last, trailingPunctuation.contains(last) {
            result.removeLast()
        }
        return result
    }
}

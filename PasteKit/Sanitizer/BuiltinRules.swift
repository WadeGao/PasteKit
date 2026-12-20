//
//  BuiltinRules.swift
//  PasteKit
//
//  内置消毒规则不再是写死在代码里的常量，而是 Resources/BuiltinRules.json。
//  改规则只要改 JSON（或者在 Application Support 里放一份自己的），重新加载即可，不用重新编译。
//

import Foundation
// MARK: - 数据结构

/// 跳转链接规则：把 host + pathPrefix 上的包装链接展开成 targetParam 指向的真实地址。
///
/// 例：https://l.facebook.com/l.php?u=<encoded>&h=AT...
/// -> host = "l.facebook.com", pathPrefix = "/l.php", targetParam = "u"
struct RedirectRule: Sendable, Equatable, Codable {
    var host: String
    var pathPrefix: String
    var targetParam: String
}

/// 一个站点的一组规则
struct BuiltinSite: Sendable, Equatable, Codable, Identifiable {
    /// 稳定标识，用于「这个站点暂时不消毒」的开关
    var id: String
    /// 展示名，例如 "Amazon"
    var name: String
    /// 命中的域名，支持子域匹配
    var domains: [String]
    /// 要删除的参数（小写）
    var params: [String]
    /// 必须保留的参数（小写）
    var keep: [String]
}

/// 整份规则文件
struct BuiltinRuleDocument: Sendable, Equatable, Codable {
    var version: Int
    var updatedAt: String
    var note: String?
    var prefixFamilies: [String]
    var globalParams: [String]
    var sites: [BuiltinSite]
    var redirects: [RedirectRule]

    static let empty = BuiltinRuleDocument(
        version: 0,
        updatedAt: "",
        note: nil,
        prefixFamilies: [],
        globalParams: [],
        sites: [],
        redirects: []
    )
}

// MARK: - 加载器

enum BuiltinRules {

    /// 规则来源
    enum Source: Equatable {
        case bundled
        case userFile(URL)
        case fallback

        var description: String {
            switch self {
            case .bundled: "Resources/BuiltinRules.json · 随 App 打包"
            case .userFile(let url): url.path
            case .fallback: "未找到规则文件"
            }
        }

        var isUserFile: Bool {
            if case .userFile = self { return true }
            return false
        }
    }

    /// 命中结果
    struct Match: Sendable, Equatable {
        /// 命中的域名 key，例如 "amazon.com"
        var domain: String
        /// 命中的站点 id，例如 "amazon"
        var siteID: String
        /// 该域名要删除的参数（小写）
        var params: Set<String>
        /// 该域名要保留的参数（小写）
        var keep: Set<String>
        /// 展示名，例如 "Amazon"
        var displayName: String
    }

    /// 伪站点 id：全局参数与跳转还原也各占一个开关
    static let globalScopeID = "global"
    static let redirectScopeID = "redirects"

    private final class BundleToken {}

    // MARK: - 快照

    private struct Snapshot {
        var document: BuiltinRuleDocument
        var source: Source
        var domainParams: [String: Set<String>]
        var domainKeep: [String: Set<String>]
        var domainDisplayNames: [String: String]
        var domainSiteIDs: [String: String]
        var globalParams: Set<String>
        var sortedGlobalParams: [String]
        var prefixes: [String]
        var redirects: [RedirectRule]
    }

    private static let lock = NSLock()
    /// 读写都在 `lock` 内，可以跨线程共享
    nonisolated(unsafe) private static var cached: Snapshot?

    private static var current: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let snapshot = build()
        cached = snapshot
        return snapshot
    }

    /// 重新读一次磁盘上的规则文件
    static func reload() {
        lock.lock()
        cached = nil
        lock.unlock()
        _ = current
    }

    /// 启动时预热，避免第一次复制链接才去解析 JSON
    static func warmUp() {
        _ = current
    }

    private static func build() -> Snapshot {
        let (document, source) = loadDocument()

        var domainParams: [String: Set<String>] = [:]
        var domainKeep: [String: Set<String>] = [:]
        var domainDisplayNames: [String: String] = [:]
        var domainSiteIDs: [String: String] = [:]

        for site in document.sites {
            let params = Set(site.params.map { $0.lowercased() })
            let keep = Set(site.keep.map { $0.lowercased() })
            for domain in site.domains {
                let key = domain.lowercased()
                guard !key.isEmpty else { continue }
                if !params.isEmpty { domainParams[key] = params }
                if !keep.isEmpty { domainKeep[key] = keep }
                domainDisplayNames[key] = site.name
                domainSiteIDs[key] = site.id
            }
        }

        return Snapshot(
            document: document,
            source: source,
            domainParams: domainParams,
            domainKeep: domainKeep,
            domainDisplayNames: domainDisplayNames,
            domainSiteIDs: domainSiteIDs,
            globalParams: Set(document.globalParams.map { $0.lowercased() }),
            sortedGlobalParams: document.globalParams.map { $0.lowercased() }.sorted(),
            prefixes: document.prefixFamilies.map { $0.lowercased() },
            redirects: document.redirects
        )
    }

    private static func loadDocument() -> (BuiltinRuleDocument, Source) {
        // 1. 用户自己放的文件优先（改规则不用重新编译）
        let userURL = userRuleFileURL
        if FileManager.default.fileExists(atPath: userURL.path) {
            do {
                let data = try Data(contentsOf: userURL)
                let document = try JSONDecoder().decode(BuiltinRuleDocument.self, from: data)
                return (document, .userFile(userURL))
            } catch {
                // 用户改坏了 JSON 就退回内置规则，但要让人知道为什么没生效
                DebugLog.write("rules: 用户规则文件无效，回退到内置规则: \(error)")
            }
        }

        // 2. App 包里的默认规则
        let bundle = Bundle(for: BundleToken.self)
        if let url = bundle.url(forResource: "BuiltinRules", withExtension: "json") {
            do {
                let data = try Data(contentsOf: url)
                let document = try JSONDecoder().decode(BuiltinRuleDocument.self, from: data)
                return (document, .bundled)
            } catch {
                NSLog("PasteKit 读取内置规则失败: \(error)")
            }
        }

        NSLog("PasteKit 没有找到内置规则文件，消毒功能将只保留用户规则")
        return (.empty, .fallback)
    }

    // MARK: - 规则文件位置

    /// 用户可编辑的规则文件：~/Library/Application Support/PasteKit/BuiltinRules.json
    static var userRuleFileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("BuiltinRules.json")
    }

    /// 把当前生效的规则写到用户目录，方便用户直接改
    @discardableResult
    static func exportUserRuleFile() -> URL? {
        let document = current.document
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        guard let data = try? encoder.encode(document) else { return nil }
        do {
            try FileManager.default.createDirectory(at: AppPaths.supportDirectory, withIntermediateDirectories: true)
            try data.write(to: userRuleFileURL, options: .atomic)
            reload()
            return userRuleFileURL
        } catch {
            NSLog("PasteKit 导出规则失败: \(error)")
            return nil
        }
    }

    /// 删掉用户目录里的规则文件，回到 App 内置版本
    static func removeUserRuleFile() {
        do {
            try FileManager.default.removeItem(at: userRuleFileURL)
        } catch {
            DebugLog.write("rules: 删除用户规则文件失败: \(error)")
        }
        reload()
    }

    // MARK: - 对外只读视图

    static var document: BuiltinRuleDocument { current.document }
    static var source: Source { current.source }
    static var sourceDescription: String { current.source.description }
    static var version: Int { current.document.version }
    static var updatedAt: String { current.document.updatedAt }
    static var sites: [BuiltinSite] { current.document.sites }

    static var globalParams: Set<String> { current.globalParams }
    static var prefixFamilies: [String] { current.prefixes }
    static var redirects: [RedirectRule] { current.redirects }
    static var domainParams: [String: Set<String>] { current.domainParams }
    static var domainKeep: [String: Set<String>] { current.domainKeep }
    static var domainDisplayNames: [String: String] { current.domainDisplayNames }

    /// 全局参数按字母序排好，给设置界面展示
    static var sortedGlobalParams: [String] { current.sortedGlobalParams }

    // MARK: - 命中

    /// 找出 host 命中的域名规则：由具体到宽泛逐级匹配子域。
    static func match(host: String) -> Match? {
        let snapshot = current
        var candidate = host.lowercased()
        guard !candidate.isEmpty else { return nil }
        if candidate.hasSuffix(".") { candidate.removeLast() }

        while !candidate.isEmpty {
            if let params = snapshot.domainParams[candidate], !params.isEmpty {
                return Match(
                    domain: candidate,
                    siteID: snapshot.domainSiteIDs[candidate] ?? candidate,
                    params: params,
                    keep: snapshot.domainKeep[candidate] ?? [],
                    displayName: snapshot.domainDisplayNames[candidate] ?? candidate
                )
            }
            guard let dot = candidate.firstIndex(of: ".") else { break }
            candidate = String(candidate[candidate.index(after: dot)...])
        }
        return nil
    }

    /// 找出 host + path 命中的跳转规则。
    static func redirectMatch(host: String, path: String) -> RedirectRule? {
        let normalizedHost = host.lowercased()
        guard !normalizedHost.isEmpty else { return nil }

        for rule in current.redirects {
            let ruleHost = rule.host.lowercased()
            guard normalizedHost == ruleHost || normalizedHost.hasSuffix("." + ruleHost) else { continue }
            if pathMatches(path, prefix: rule.pathPrefix) { return rule }
        }
        return nil
    }

    private static func pathMatches(_ path: String, prefix: String) -> Bool {
        if prefix.isEmpty || prefix == "/" { return true }
        if path == prefix { return true }
        guard path.hasPrefix(prefix) else { return false }
        if prefix.hasSuffix("/") { return true }
        let next = path[path.index(path.startIndex, offsetBy: prefix.count)]
        return next == "/"
    }
}

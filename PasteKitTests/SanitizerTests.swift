//
//  SanitizerTests.swift
//  PasteKitTests
//
//  Created by wade on 12/2/26.
//

import Foundation
import Testing
@testable import PasteKit

@Suite("URL 消毒")
struct SanitizerTests {

    // MARK: - 辅助

    private func sanitize(_ input: String, _ rules: SanitizerRules = .default) -> SanitizeResult? {
        URLSanitizer.sanitize(input, rules: rules)
    }

    private func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    // MARK: - 基础场景

    @Test("典型 UTM 链接只删除追踪参数")
    func removesUTMParameters() throws {
        let result = try #require(sanitize("https://example.com/page?utm_source=news&utm_medium=email&id=42"))
        #expect(result.sanitized == "https://example.com/page?id=42")
        #expect(result.removedParams == ["utm_source", "utm_medium"])
        #expect(result.matchedRule == "Builtin:Global")
        #expect(result.changed)
        #expect(result.original == "https://example.com/page?utm_source=news&utm_medium=email&id=42")
    }

    @Test("保留其余参数的顺序与取值")
    func keepsParameterOrder() throws {
        let result = try #require(sanitize("https://example.com/p?b=2&utm_source=x&a=1&utm_medium=y"))
        #expect(result.sanitized == "https://example.com/p?b=2&a=1")
    }

    @Test("参数名比较大小写不敏感")
    func parameterNamesAreCaseInsensitive() throws {
        let result = try #require(sanitize("https://example.com/a?UTM_SOURCE=x&Utm_Medium=y&Id=9"))
        #expect(result.sanitized == "https://example.com/a?Id=9")
        #expect(result.removedParams == ["UTM_SOURCE", "Utm_Medium"])
    }

    @Test("裸域名补全 https 并消毒")
    func completesBareDomain() throws {
        let result = try #require(sanitize("www.bilibili.com/video/BV1xx?spm_id_from=333.999&vd_source=abc&p=2"))
        #expect(result.sanitized == "https://www.bilibili.com/video/BV1xx?p=2")
        #expect(result.matchedRule == "Builtin:Bilibili")
        #expect(result.changed)
    }

    @Test("无 query 的链接保持原样")
    func leavesCleanURLAlone() throws {
        let result = try #require(sanitize("https://example.com/a/b"))
        #expect(result.sanitized == "https://example.com/a/b")
        #expect(result.changed == false)
        #expect(result.removedParams.isEmpty)
        #expect(result.matchedRule == nil)
    }

    @Test("query 清空后去掉问号，fragment 清空后去掉井号")
    func dropsEmptyQueryAndFragment() throws {
        #expect(sanitize("https://example.com/p?utm_source=x")?.sanitized == "https://example.com/p")
        #expect(sanitize("https://example.com/p#utm_source=x")?.sanitized == "https://example.com/p")
        #expect(sanitize("https://example.com/p?utm_source=x&fbclid=y#utm_medium=z")?.sanitized == "https://example.com/p")
    }

    // MARK: - 站点规则

    @Test("YouTube 删除 si / feature，保留 v / list / index")
    func youtube() throws {
        let result = try #require(sanitize("https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=AbCdEf&feature=share&list=PL123&index=2"))
        #expect(result.sanitized == "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123&index=2")
        #expect(result.matchedRule == "Builtin:YouTube")
    }

    @Test("Amazon 删除 tag / ref_ / th / psc，路径里的 ASIN 不动")
    func amazon() throws {
        let result = try #require(sanitize("https://www.amazon.com/dp/B08N5WRWNW?tag=abc-20&ref_=nav_cs&th=1&psc=1"))
        #expect(result.sanitized == "https://www.amazon.com/dp/B08N5WRWNW")
        #expect(result.matchedRule == "Builtin:Amazon")

        let uk = try #require(sanitize("https://www.amazon.co.uk/dp/B01ABCDE?tag=x-21&ref_=abc"))
        #expect(uk.sanitized == "https://www.amazon.co.uk/dp/B01ABCDE")
    }

    @Test("功能性参数不被误删")
    func keepsFunctionalParameters() throws {
        #expect(sanitize("https://item.taobao.com/item.htm?id=123&spm=a1z10.1&skuId=456")?.sanitized
                == "https://item.taobao.com/item.htm?id=123&skuId=456")
        #expect(sanitize("https://www.zhihu.com/question/123/answer/456?utm_source=wechat&utm_psn=789")?.sanitized
                == "https://www.zhihu.com/question/123/answer/456")
        #expect(sanitize("https://x.com/user/status/1234567890?s=20&t=abcd")?.sanitized
                == "https://x.com/user/status/1234567890")
        #expect(sanitize("https://www.google.com/search?q=swift&start=10&ved=0ahUKE&ei=abc")?.sanitized
                == "https://www.google.com/search?q=swift&start=10")
        #expect(sanitize("https://www.reddit.com/r/swift/comments/abc/title/?share_id=xyz&context=3&sort=top")?.sanitized
                == "https://www.reddit.com/r/swift/comments/abc/title/?context=3&sort=top")
        #expect(sanitize("https://github.com/apple/swift/pull/123?plain=1")?.changed == false)
    }

    @Test("其它站点：微博 / 抖音 / Spotify / 公众号 / 小红书 / TikTok / LinkedIn / Pinterest / eBay")
    func otherSites() throws {
        #expect(sanitize("https://weibo.com/1234/AbCd?from=page&wvr=6&refer_flag=1001030103_&type=comment")?.sanitized
                == "https://weibo.com/1234/AbCd")
        #expect(sanitize("https://www.douyin.com/video/7234?previous_page=app_code_link&enter_from=web_code_link&sec_uid=MS4w")?.sanitized
                == "https://www.douyin.com/video/7234?sec_uid=MS4w")
        #expect(sanitize("https://open.spotify.com/track/xyz?si=abc&context=home")?.sanitized
                == "https://open.spotify.com/track/xyz")
        #expect(sanitize("https://mp.weixin.qq.com/s/AbCd?scene=21&srcid=xyz&chksm=abc&from=timeline")?.sanitized
                == "https://mp.weixin.qq.com/s/AbCd?chksm=abc")
        #expect(sanitize("https://www.xiaohongshu.com/explore/123?xsec_token=AB&apptime=17")?.sanitized
                == "https://www.xiaohongshu.com/explore/123?xsec_token=AB")
        #expect(sanitize("https://www.tiktok.com/@user/video/123?is_from_webapp=1&sender_device=pc&web_id=456")?.sanitized
                == "https://www.tiktok.com/@user/video/123")
        #expect(sanitize("https://www.linkedin.com/posts/abc?trk=public_post&trackingId=xyz")?.sanitized
                == "https://www.linkedin.com/posts/abc")
        #expect(sanitize("https://www.pinterest.com/pin/123/?invite_code=abc&sfo=1")?.sanitized
                == "https://www.pinterest.com/pin/123/")
        #expect(sanitize("https://www.ebay.com/itm/123?_trkparms=abc&hash=item1&campid=5")?.sanitized
                == "https://www.ebay.com/itm/123")
    }

    // MARK: - 跳转链接

    @Test("Facebook 跳转链接展开并递归消毒")
    func unwrapsFacebookRedirect() throws {
        let target = "https://example.com/post?utm_source=fb&id=7"
        let input = "https://l.facebook.com/l.php?u=\(percentEncode(target))&h=AT0abc"
        let result = try #require(sanitize(input))
        #expect(result.sanitized == "https://example.com/post?id=7")
        #expect(result.matchedRule == "Redirect:l.facebook.com")
        #expect(result.changed)
    }

    @Test("关闭跳转展开后保持原样")
    func keepsRedirectWhenDisabled() throws {
        var rules = SanitizerRules.default
        rules.unwrapRedirects = false
        let input = "https://l.facebook.com/l.php?u=\(percentEncode("https://example.com/post?utm_source=fb"))&h=AT0"
        let result = try #require(sanitize(input, rules))
        #expect(result.sanitized == input)
        #expect(result.changed == false)
    }

    @Test("多层跳转递归展开且不死循环")
    func unwrapsNestedRedirects() throws {
        let inner = "https://example.com/x?utm_source=1"
        let level1 = "https://www.google.com/url?q=\(percentEncode(inner))"
        let level0 = "https://l.facebook.com/l.php?u=\(percentEncode(level1))&h=AT0"
        #expect(sanitize(level0)?.sanitized == "https://example.com/x")

        let loop = "https://l.facebook.com/l.php?u=\(percentEncode("https://l.facebook.com/l.php?u=abc"))"
        #expect(sanitize(loop) != nil)
    }

    // MARK: - 编码 / 文本

    @Test("不做 percent-encoding 往返")
    func preservesEncoding() throws {
        #expect(sanitize("https://example.com/search?q=%E4%B8%AD%E6%96%87&utm_source=wx")?.sanitized
                == "https://example.com/search?q=%E4%B8%AD%E6%96%87")
        #expect(sanitize("https://example.com/p?a=%2F%3F%26&utm_source=x")?.sanitized
                == "https://example.com/p?a=%2F%3F%26")
        #expect(sanitize("https://example.com/路径/页面?utm_source=x&name=中文")?.sanitized
                == "https://example.com/路径/页面?name=中文")
    }

    @Test("解析边界：IPv6 / userinfo / 端口 / 大小写")
    func parsingBoundaries() throws {
        #expect(sanitize("https://[2001:db8::1]:8080/p?utm_source=x")?.sanitized
                == "https://[2001:db8::1]:8080/p")
        #expect(sanitize("https://user:pass@example.com/p?utm_source=x&id=1")?.sanitized
                == "https://user:pass@example.com/p?id=1")
        #expect(sanitize("http://example.com:8080/p?utm_source=x")?.sanitized
                == "http://example.com:8080/p")
        #expect(sanitize("HTTPS://EXAMPLE.COM/Path?utm_source=x")?.sanitized
                == "HTTPS://EXAMPLE.COM/Path")
    }

    @Test("fragment 追踪清理")
    func cleansFragment() throws {
        #expect(sanitize("https://example.com/p?x=1#:~:text=hello%20world")?.sanitized == "https://example.com/p?x=1")
        #expect(sanitize("https://example.com/p#section:~:text=abc")?.sanitized == "https://example.com/p#section")
        #expect(sanitize("https://example.com/p#section-2")?.sanitized == "https://example.com/p#section-2")
        #expect(sanitize("https://example.com/p#section-2")?.changed == false)

        var rules = SanitizerRules.default
        rules.removeFragmentTracking = false
        #expect(sanitize("https://example.com/p?x=1#:~:text=hello", rules)?.sanitized
                == "https://example.com/p?x=1#:~:text=hello")
    }

    // MARK: - 开关与识别

    @Test("关闭消毒时原样返回")
    func disabledRules() throws {
        var rules = SanitizerRules.default
        rules.enabled = false
        let input = "www.bilibili.com/video/BV1xx?spm_id_from=333.999"
        let result = try #require(sanitize(input, rules))
        #expect(result.sanitized == input)
        #expect(result.changed == false)
        #expect(result.removedParams.isEmpty)
        #expect(URLSanitizer.looksLikeURL(input))
    }

    @Test("不是链接时返回 nil")
    func rejectsNonURLs() {
        #expect(sanitize("hello world") == nil)
        #expect(sanitize("") == nil)
        #expect(sanitize("ftp://example.com/a?utm_source=x") == nil)
        #expect(sanitize("www.example.com") == nil)
        #expect(sanitize("image.png?size=2") == nil)
    }

    @Test("looksLikeURL 判定")
    func looksLikeURL() {
        #expect(URLSanitizer.looksLikeURL("https://example.com/a?utm_source=x"))
        #expect(URLSanitizer.looksLikeURL("http://example.com"))
        #expect(URLSanitizer.looksLikeURL("www.bilibili.com/video/BV1xx?spm_id_from=1"))
        #expect(URLSanitizer.looksLikeURL("  https://example.com/a  "))
        #expect(URLSanitizer.looksLikeURL("hello world") == false)
        #expect(URLSanitizer.looksLikeURL("www.example.com") == false)
        #expect(URLSanitizer.looksLikeURL("看这个 https://example.com/a 很好") == false)
    }

    @Test("从文本中抽取第一个链接")
    func extractsFirstURL() {
        #expect(URLSanitizer.extractFirstURL(from: "看看这个 https://www.bilibili.com/video/BV1xx?spm_id_from=333.999 很不错")
                == "https://www.bilibili.com/video/BV1xx?spm_id_from=333.999")
        #expect(URLSanitizer.extractFirstURL(from: "链接：https://example.com/a?utm_source=x。")
                == "https://example.com/a?utm_source=x")
        #expect(URLSanitizer.extractFirstURL(from: "没有链接的一段话") == nil)
        #expect(URLSanitizer.extractFirstURL(from: "看 www.zhihu.com/question/1/answer/2?utm_source=wx 这个")
                == "www.zhihu.com/question/1/answer/2?utm_source=wx")
    }

    // MARK: - 用户规则

    @Test("用户规则 keep 例外覆盖内置规则")
    func userRuleKeepWins() throws {
        var rules = SanitizerRules.default
        rules.userRules = [UserRule(domain: "example.com", params: ["ref"], keep: ["utm_source"], note: "测试")]
        let result = try #require(sanitize("https://example.com/a?utm_source=x&ref=y&id=1", rules))
        #expect(result.sanitized == "https://example.com/a?utm_source=x&id=1")
        #expect(result.removedParams == ["ref"])
        #expect(result.matchedRule == "User:example.com")
    }

    @Test("*.example.com 通配与裸域名匹配子域")
    func userRuleWildcards() throws {
        var wildcard = SanitizerRules.default
        wildcard.userRules = [UserRule(domain: "*.example.com", params: ["Foo"])]
        #expect(sanitize("https://sub.example.com/a?foo=1&bar=2", wildcard)?.sanitized
                == "https://sub.example.com/a?bar=2")
        #expect(sanitize("https://a.b.example.com/x?foo=1", wildcard)?.sanitized
                == "https://a.b.example.com/x")

        var bare = SanitizerRules.default
        bare.userRules = [UserRule(domain: "example.com", params: ["zzz"])]
        #expect(sanitize("https://deep.sub.example.com/a?zzz=1&ok=2", bare)?.sanitized
                == "https://deep.sub.example.com/a?ok=2")
    }

    @Test("userParams(forHost:) 的返回值")
    func userParamsLookup() {
        let rules = SanitizerRules(userRules: [
            UserRule(domain: "Example.COM", params: ["Foo"], keep: ["Bar"]),
            UserRule(domain: "*.sub.example.com", params: ["baz"]),
        ])
        let hit = rules.userParams(forHost: "www.example.com")
        #expect(hit.params == ["foo"])
        #expect(hit.keep == ["bar"])
        #expect(hit.ruleName == "User:example.com")

        let deep = rules.userParams(forHost: "a.sub.example.com")
        #expect(deep.params.contains("baz"))
        #expect(deep.ruleName == "User:sub.example.com")

        #expect(rules.userParams(forHost: "other.com").ruleName == nil)
    }

    // MARK: - 幂等与规则数据

    @Test("幂等：对结果再消毒 changed = false")
    func idempotent() throws {
        let inputs = [
            "https://example.com/page?utm_source=news&utm_medium=email&id=42",
            "www.bilibili.com/video/BV1xx?spm_id_from=333.999&p=2",
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc&list=PL1",
            "https://www.amazon.com/dp/B08N5WRWNW?tag=abc-20",
            "https://example.com/p?utm_source=x#utm_campaign=y",
            "https://item.taobao.com/item.htm?id=123&spm=a1z10&skuId=456",
        ]
        for input in inputs {
            let first = try #require(sanitize(input))
            let second = try #require(sanitize(first.sanitized))
            #expect(second.changed == false, "重复消毒应无变化：\(input)")
            #expect(second.sanitized == first.sanitized)
        }
    }

    @Test("内置规则集完整性")
    func builtinRulesSanity() {
        #expect(BuiltinRules.globalParams.contains("utm_source"))
        #expect(BuiltinRules.globalParams.contains("fbclid"))
        #expect(BuiltinRules.globalParams.contains("gclid"))
        #expect(BuiltinRules.globalParams.contains("msclkid"))
        #expect(BuiltinRules.globalParams.contains("guce_referrer_sig"))
        #expect(BuiltinRules.domainParams["amazon.com"]?.contains("tag") == true)
        #expect(BuiltinRules.domainParams["youtube.com"]?.contains("si") == true)
        #expect(BuiltinRules.domainParams["bilibili.com"]?.contains("spm_id_from") == true)
        #expect(BuiltinRules.domainParams["taobao.com"]?.contains("skuid") == false)
        #expect(BuiltinRules.domainKeep["bilibili.com"]?.contains("p") == true)
        #expect(BuiltinRules.redirects.contains(RedirectRule(host: "l.facebook.com", pathPrefix: "/l.php", targetParam: "u")))
        #expect(BuiltinRules.domainDisplayNames["amazon.com"] == "Amazon")
    }

    @Test("性能：单次消毒远低于 0.5ms")
    func performance() throws {
        let samples = [
            "https://www.bilibili.com/video/BV1xx?spm_id_from=333.999&vd_source=abc&p=2&share_source=copy_web",
            "https://example.com/page?utm_source=news&utm_medium=email&id=42&fbclid=xyz",
            "https://www.amazon.com/dp/B08N5WRWNW?tag=abc-20&ref_=nav_cs&th=1&psc=1",
        ]

        // 先跑一遍预热，把静态规则表的首次加载排除掉
        for sample in samples { _ = sanitize(sample) }

        // CI 机器会被别的任务抢占，取多轮里最快的一轮，避免偶发调度抖动
        let rounds = 3
        let iterations = 500
        var sink = 0
        var best = Double.greatestFiniteMagnitude

        for _ in 0..<rounds {
            let start = DispatchTime.now()
            for _ in 0..<iterations {
                for sample in samples {
                    sink &+= sanitize(sample)?.sanitized.count ?? 0
                }
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
            best = min(best, elapsed / Double(iterations * samples.count))
        }

        #expect(sink > 0)
        #expect(best < 0.5, "单次消毒耗时 \(best)ms")
    }
}

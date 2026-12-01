<div align="center">
  <img src="Docs/icon.png" width="118" alt="PasteKit" />
  <h1>PasteKit</h1>
  <p><b>一个会在复制时顺手把链接洗干净 macOS 剪贴板工具。</b></p>
  <p><a href="README.md">English</a> · 中文</p>
  <p>
    <a href="https://github.com/WadeGao/PasteKit/releases/latest"><img src="https://img.shields.io/github/v/tag/WadeGao/PasteKit?label=release&style=flat-square" alt="Release"></a>
    <a href="https://github.com/WadeGao/PasteKit/stargazers"><img src="https://img.shields.io/github/stars/WadeGao/PasteKit?style=flat-square" alt="Stars"></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Swift-native-orange?style=flat-square" alt="Swift">
    <img src="https://img.shields.io/badge/network-none-green?style=flat-square" alt="不联网">
    <img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT">
  </p>
</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/hero-dark.png" />
    <img src="Docs/hero-light.png" alt="PasteKit 历史面板" width="1000" />
  </picture>
</p>

## 为什么

剪贴板工具都会记住你复制过什么，PasteKit 还顺手把内容洗干净：从公众号、搜索结果或者分享面板复制一个链接，追踪参数在进入剪贴板之前就已经被去掉了。

它是一个用 Swift 写的原生菜单栏 App——没有 Electron、没有 WebView、没有第三方依赖、**一行联网代码都没有**。常驻菜单栏，空闲时几乎不占资源，一个快捷键就能呼出或收起。

## 功能

- **是面板，不是窗口**：在任何地方按 `⇧⌘V`，或者点菜单栏图标——面板会像 Stats、Magpie 那样从图标下方展开，**顶部中心与图标中心对齐**，`⎋` 立刻收起。
- **双栏检查器**：左边一列记录负责扫读和上下键选择，右边显示全文（搜索词高亮）、图片原尺寸、文件路径，或者链接的消毒前后对照；只想随手拿一条时，`⌘⇧I` 收成 400pt 单栏。
- **消毒过程看得见**：被移除的参数逐条列出，原始地址仍然可以选中复制；确实需要原链接时，`⌥⏎` 直接粘贴未消毒的版本。
- **规则是数据不是代码**：142 个全局参数和 81 条域名规则都放在 JSON 文件里，改完在设置里点「重新加载」即可，**不用重新编译**。放到 `~/Library/Application Support/PasteKit/BuiltinRules.json` 的文件优先于 App 内置版本。
- **可以按站点关**：「内置规则」页把 29 个站点和两个全局分组摊开列出，每组一个开关，支持按站点、域名或参数实时检索。
- **直接改写剪贴板**：默认开启。连不经过面板的 `⌘V` 粘出来的都是干净链接，你甚至不用打开面板。
- **该轻的地方很轻**：350ms 只比一次 `changeCount`、预编译 SQLite 语句、只加载 8KB 预览、图片只解码缩略图。
- **天然离线**：没有统计、没有更新检查、没有网络权限，所有数据都在 `~/Library/Application Support/PasteKit`。
- **原生到底**：系统语义色、跟随你的强调色、浅色深色、增强对比度——SwiftUI + AppKit 实现，不是套壳网页。

## 更多细节

<p align="center">
  <img src="Docs/screenshots/panel-text.png" width="49%" alt="文本预览" />
  <img src="Docs/screenshots/panel-image.png" width="49%" alt="图片预览" />
</p>
<p align="center">
  <img src="Docs/screenshots/panel-compact.png" width="32%" alt="紧凑模式" />
</p>

<p align="center">
  <img src="Docs/screenshots/settings-builtinRules.png" width="100%" alt="内置规则" />
</p>

## 快捷键

| 操作 | 按键 |
| :--- | :--- |
| 呼出面板 | `⇧⌘V`（可自定义） |
| 展开 / 收起右侧预览 | `⌘⇧I` |
| 在历史中移动 | `↑` `↓` |
| 粘贴到当前应用 | `⏎` |
| 只复制不粘贴 | `⌘⏎` |
| 粘贴未消毒的原文 | `⌥⏎` |
| 快速粘贴前 9 条 | `⌘1` … `⌘9` |
| 删除选中记录 | `⌫` |
| 关闭面板 | `⎋` |

## 链接消毒

```text
复制    https://sspai.com/post/79042?utm_source=wechat&utm_medium=social&utm_campaign=share
粘贴    https://sspai.com/post/79042
```

| 处理范围 | 说明 |
| :--- | :--- |
| 全局参数 | 142 个，包含 `utm_*` 系列、`fbclid`、`gclid`、`msclkid`、`igshid`、`spm`、`vd_source` |
| 站点规则 | 29 个站点、81 个域名：Amazon、YouTube、Bilibili、知乎、微博、淘宝、京东、LinkedIn、Instagram、TikTok、Spotify、Pinterest、Reddit、抖音、Google、eBay 等 |
| 跳转还原 | `l.facebook.com/l.php`、`google.com/url`、`youtube.com/redirect`、`link.zhihu.com` 等 12 条 |
| 保留名单 | `v=`、`id=`、`p=`、ASIN 这类功能性参数永不误删 |
| 自定义规则 | 「域名 → 参数列表」，支持 `*.example.com` 通配，在设置里维护 |
| 试一试 | 设置页粘贴任意链接，立刻看到会被删掉哪些参数 |

## 安装

从 [Releases](https://github.com/WadeGao/PasteKit/releases/latest) 下载最新 **DMG**，打开后把 PasteKit 拖进「应用程序」。需要 **macOS 14.0** 或更高版本。

首次运行如果希望 `⏎` 直接粘贴到当前应用，请在「系统设置 → 隐私与安全性 → 辅助功能」里勾选 PasteKit；不授权也能用，只是 `⏎` 变成「复制到剪贴板」。

从源码构建：

```bash
git clone https://github.com/WadeGao/PasteKit.git
cd PasteKit
open PasteKit.xcodeproj    # 或者：xcodebuild -scheme PasteKit -configuration Release build
```

## 实现要点

| 环节 | 做法 |
| :--- | :--- |
| 监听剪贴板 | 350ms 定时器只比较一次 `changeCount`，没变化立刻返回，空闲占用基本为 0 |
| 存储 | 直接调用系统 `libsqlite3`，语句预编译复用 + WAL，单条写入在微秒级 |
| 内存 | 列表只保留每条前 8KB 预览（600 条约 1–2MB），粘贴时再按 id 读回全文 |
| 图片 | 原图存磁盘，列表只解码 420px 缩略图，`NSCache` 缓存，滚动不重复解码 |
| 界面 | 面板与视图树只创建一次、反复复用；不用 SwiftData、不用 WebView、无第三方依赖 |
| 快捷键 | Carbon `RegisterEventHotKey`，系统级热键通道，不吃输入法、不需要辅助功能权限 |
| 菜单栏图标 | 画进固定 18×18pt 画布，同时提供 1x / 2x 位图，外接屏上清晰且不会被裁切 |

## 打包

```bash
./scripts/make-dmg.sh                # 签名 → build/release/PasteKit-1.0.dmg
./scripts/make-dmg.sh --universal    # arm64 + x86_64
./scripts/make-dmg.sh --notarize     # 公证 + 装订，对外分发必做
```

签名需要 **Developer ID Application** 证书（付费开发者账号），公证还需要 App Store Connect 密钥或存好的钥匙串 profile。这些都没有时，脚本照样能产出可用的 ad-hoc DMG——用户首次打开需要右键 → 打开。

推一个 `v*` 标签会触发 [Release workflow](.github/workflows/release.yml)：测试 → 签名 → 公证 → 发布。缺凭据时不会失败，而是降级产出 ad-hoc 包。

## 常见问题

- **会联网吗？** 不会，工程里没有任何网络代码。
- **数据存在哪？** `~/Library/Application Support/PasteKit/`——`history.sqlite`、`Blobs/`（原图）、`Thumbs/`（缩略图）。删掉这个文件夹就回到全新状态。
- **会记录密码吗？** 不会。密码管理器会给内容打上 `org.nspasteboard.ConcealedType` 标记，PasteKit 会跳过。
- **为什么还要专门消毒链接？** 因为大家复制到的链接，大多已经带着别人的追踪参数；在复制那一刻处理是最省事的位置。
- **能整体关掉消毒吗？** 可以，一个总开关，加上按站点、按分组的开关，再叠你自己的规则。

## 许可

MIT，见 [LICENSE](LICENSE)。

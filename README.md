<div align="center">
  <img src="Docs/icon.png" width="118" alt="PasteKit" />
  <h1>PasteKit</h1>
  <p><b>A clipboard manager for macOS that cleans links while it copies them.</b></p>
  <p>English · <a href="README_CN.md">中文</a></p>
  <p>
    <a href="https://github.com/WadeGao/PasteKit/releases/latest"><img src="https://img.shields.io/github/v/tag/WadeGao/PasteKit?label=release&style=flat-square" alt="Release"></a>
    <a href="https://github.com/WadeGao/PasteKit/stargazers"><img src="https://img.shields.io/github/stars/WadeGao/PasteKit?style=flat-square" alt="Stars"></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Swift-native-orange?style=flat-square" alt="Swift">
    <img src="https://img.shields.io/badge/network-none-green?style=flat-square" alt="No network">
    <img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT">
  </p>
</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/hero-dark.png" />
    <img src="Docs/hero-light.png" alt="PasteKit history panel" width="1000" />
  </picture>
</p>

## Why

Every clipboard manager remembers what you copied. PasteKit also cleans it: copy a link from a newsletter, a search result or a share sheet, and the tracking parameters are stripped before the link ever reaches your clipboard.

It is a native menu bar app written in Swift — no Electron, no WebView, no third-party dependencies, no network code at all. It sits in your menu bar, costs almost nothing when idle, and gets out of the way in one keystroke.

## Features

- **A panel, not a window**: press `⇧⌘V` anywhere, or click the menu bar icon and the panel drops down from it, centered under the icon the way Stats and Magpie do. Press `⎋` and it is gone.
- **Two-pane inspector**: the list on the left is for scanning and arrow keys, the right side shows the full text with search hits highlighted, an image at real size, file paths, or a link's before-and-after. `⌘⇧I` collapses it to a 400 pt list when you only want to grab something.
- **Link sanitizing that shows its work**: removed parameters are listed one by one, the original URL stays selectable, and `⌥⏎` pastes the untouched version when you actually need it.
- **Rules are data, not code**: all 142 global parameters and 81 domain rules live in a JSON file. Edit it, hit Reload in settings, done — no rebuild. A copy in `~/Library/Application Support/PasteKit/BuiltinRules.json` overrides the bundled one.
- **Turn it down per site**: the Built-in Rules page lists all 29 sites and both global groups with individual switches, searchable by site, domain or parameter.
- **Rewrite the clipboard itself**: with this on (default), even a plain `⌘V` pastes the clean link — you do not have to open the panel at all.
- **Small on purpose**: a 350 ms `changeCount` poll, prepared SQLite statements, 8 KB previews, thumbnail-only image decoding.
- **Offline by design**: no analytics, no update checks, no network entitlement. Everything stays in `~/Library/Application Support/PasteKit`.
- **Native throughout**: system semantic colors, your accent color, light and dark, increased contrast — built with SwiftUI and AppKit, not a web page in a frame.

## A closer look

<p align="center">
  <img src="Docs/screenshots/panel-text.png" width="49%" alt="Text preview" />
  <img src="Docs/screenshots/panel-image.png" width="49%" alt="Image preview" />
</p>
<p align="center">
  <img src="Docs/screenshots/panel-compact.png" width="32%" alt="Compact mode" />
</p>

<p align="center">
  <img src="Docs/screenshots/settings-builtinRules.png" width="100%" alt="Built-in rules" />
</p>

## Shortcuts

| Action | Keys |
| :--- | :--- |
| Open the panel | `⇧⌘V` (customizable) |
| Expand / collapse the preview | `⌘⇧I` |
| Move through history | `↑` `↓` |
| Paste into the frontmost app | `⏎` |
| Copy only | `⌘⏎` |
| Paste the original, unsanitized link | `⌥⏎` |
| Paste one of the first nine | `⌘1` … `⌘9` |
| Delete the selected entry | `⌫` |
| Close | `⎋` |

## Link sanitizing

```text
copied    https://sspai.com/post/79042?utm_source=wechat&utm_medium=social&utm_campaign=share
pasted    https://sspai.com/post/79042
```

| What it handles | Detail |
| :--- | :--- |
| Global parameters | 142 of them, including `utm_*` families, `fbclid`, `gclid`, `msclkid`, `igshid`, `spm`, `vd_source` |
| Site rules | 81 domains across 29 sites: Amazon, YouTube, Bilibili, Zhihu, Weibo, Taobao, JD, LinkedIn, Instagram, TikTok, Spotify, Pinterest, Reddit, Douyin, Google, eBay and more |
| Redirect unwrapping | `l.facebook.com/l.php`, `google.com/url`, `youtube.com/redirect`, `link.zhihu.com` and nine more |
| Keep lists | Functional parameters such as `v=`, `id=`, `p=` and ASIN are never removed |
| Your own rules | Domain → parameter lists, with `*.example.com` wildcards, editable in settings |
| Live test | Paste any URL into the test field and see exactly what would be removed |

## Install

Download the latest **DMG** from [Releases](https://github.com/WadeGao/PasteKit/releases/latest), open it and drag PasteKit into Applications. Requires **macOS 14.0** or later.

On first launch, grant **Accessibility** in System Settings → Privacy & Security if you want `⏎` to paste straight into the frontmost app. Without it, `⏎` still copies to the clipboard.

Building from source:

```bash
git clone https://github.com/WadeGao/PasteKit.git
cd PasteKit
open PasteKit.xcodeproj    # or: xcodebuild -scheme PasteKit -configuration Release build
```

## Under the hood

| Concern | Approach |
| :--- | :--- |
| Clipboard watching | A 350 ms timer that only compares `changeCount`; idle cost is effectively zero |
| Storage | System `libsqlite3` with prepared, reused statements and WAL; writes take microseconds |
| Memory | Only the first 8 KB of each entry is kept in memory (≈1–2 MB for 600 entries); the full text is read back on paste |
| Images | Originals on disk, only 420 px thumbnails decoded for the list, cached in an `NSCache` |
| UI | The panel and its view tree are built once and reused; no SwiftData, no WebView, no dependencies |
| Hotkey | Carbon `RegisterEventHotKey` — a system-level hotkey that ignores input methods and needs no Accessibility permission |
| Menu bar icon | Drawn into a fixed 18×18 pt canvas at both 1x and 2x, so it renders crisply and is never clipped on external displays |

## Packaging

```bash
./scripts/make-dmg.sh                # sign → build/release/PasteKit-1.0.dmg
./scripts/make-dmg.sh --universal    # arm64 + x86_64
./scripts/make-dmg.sh --notarize     # notarize and staple for distribution
```

Signing needs a **Developer ID Application** certificate (paid Apple Developer Program); notarization also needs an App Store Connect key or a stored keychain profile. Without any of that the script still produces a working ad-hoc DMG — Gatekeeper will ask users to right-click → Open once.

Pushing a `v*` tag runs the [Release workflow](.github/workflows/release.yml): tests, sign, notarize, publish. It degrades to an ad-hoc build instead of failing when the secrets are missing.

## FAQ

- **Does it phone home?** No. There is no network code in the project at all.
- **Where is my data?** `~/Library/Application Support/PasteKit/` — `history.sqlite`, `Blobs/` (original images), `Thumbs/` (thumbnails). Delete the folder and you are back to zero.
- **Does it record passwords?** No. Password managers mark their copies with `org.nspasteboard.ConcealedType` and PasteKit skips those.
- **Why not just a plain clipboard history?** Because most links people copy are already carrying someone else's tracking. Cleaning them at copy time is the cheapest place to fix it.
- **Can I disable the sanitizer?** Yes — one master switch, plus per-site and per-group switches, plus your own rules on top.

## License

MIT. See [LICENSE](LICENSE).

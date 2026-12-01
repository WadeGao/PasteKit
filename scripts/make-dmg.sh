#!/usr/bin/env bash
#
# 打 Release 包并生成 DMG。
#
#   ./scripts/make-dmg.sh                 自动挑签名身份，产物在 build/release/
#   ./scripts/make-dmg.sh --ad-hoc        不签名，仅本机自测
#   ./scripts/make-dmg.sh --notarize      签名后送公证
#   ./scripts/make-dmg.sh --universal     arm64 + x86_64
#   ./scripts/make-dmg.sh --identity "Developer ID Application: 名字 (TEAMID)"
#   ./scripts/make-dmg.sh --output /path
#
# 公证凭据：本机用 xcrun notarytool store-credentials PasteKitNotary ...
# CI 用 NOTARY_KEY_PATH / NOTARY_KEY_ID / NOTARY_ISSUER。
#
set -euo pipefail

# ---------- 可调参数 ----------
APP_NAME="PasteKit"
SCHEME="PasteKit"
PROJECT="PasteKit.xcodeproj"
BUNDLE_ID="io.wadegao.PasteKit"
# @Observable / ContentUnavailableView 要求 macOS 14
MIN_MACOS="14.0"

# ---------- 参数解析 ----------
IDENTITY=""
AD_HOC=0
NOTARIZE=0
UNIVERSAL=0
KEYCHAIN_PROFILE="PasteKitNotary"
OUTPUT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity) IDENTITY="${2:-}"; shift 2 ;;
    --ad-hoc) AD_HOC=1; shift ;;
    --notarize) NOTARIZE=1; shift ;;
    --universal) UNIVERSAL=1; shift ;;
    --keychain-profile) KEYCHAIN_PROFILE="${2:-}"; shift 2 ;;
    --output) OUTPUT_DIR="${2:-}"; shift 2 ;;
    -h|--help)
      sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUILD_DIR="$ROOT/build/release"
DERIVED="$BUILD_DIR/DerivedData"
STAGE="$BUILD_DIR/dmg-stage"
OUTPUT_DIR="${OUTPUT_DIR:-$BUILD_DIR}"
mkdir -p "$OUTPUT_DIR"

# ---------- 版本号 ----------
# 工程文件是 JSON 格式，从 MARKETING_VERSION 取；CI 可以用环境变量覆盖
VERSION="${MARKETING_VERSION:-$(sed -n 's/.*"MARKETING_VERSION": *"\([^"]*\)".*/\1/p' "$PROJECT/project.xcproj" | head -1)}"
VERSION="${VERSION:-1.0}"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"

echo "$APP_NAME $VERSION (build $BUILD_NUMBER)"

# ---------- 签名身份 ----------
# CI 直接给环境变量，跳过钥匙串搜索
if [[ "$AD_HOC" -eq 0 && -z "$IDENTITY" && -n "${SIGNING_IDENTITY:-}" ]]; then
  IDENTITY="$SIGNING_IDENTITY"
fi

if [[ "$AD_HOC" -eq 0 && -z "$IDENTITY" ]]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application"; then
    IDENTITY="$(security find-identity -v -p codesigning \
      | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Development"; then
    IDENTITY="$(security find-identity -v -p codesigning \
      | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)"
    echo "! 没有 Developer ID 证书，改用开发证书：$IDENTITY"
    echo "  这个包换台 Mac 会被 Gatekeeper 拦，只适合自用。"
  fi
fi

SIGN_ARGS=()
if [[ "$AD_HOC" -eq 1 || -z "$IDENTITY" ]]; then
  echo "签名：ad-hoc"
else
  echo "签名：$IDENTITY"
fi

ARCH_ARGS=(ARCHS=arm64 ONLY_ACTIVE_ARCH=NO)
if [[ "$UNIVERSAL" -eq 1 ]]; then
  ARCH_ARGS=(ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO)
fi

# 身份名写错就早点报错，别等 codesign 才失败
if [[ "$AD_HOC" -eq 0 && -n "$IDENTITY" ]]; then
  if ! security find-identity -v -p codesigning 2>/dev/null | grep -qF "$IDENTITY"; then
    echo "✗ 钥匙串里找不到签名身份：" >&2
    echo "   $IDENTITY" >&2
    echo "   当前可用身份：" >&2
    security find-identity -v -p codesigning 2>/dev/null | sed 's/^/     /' >&2
    exit 1
  fi
fi

# ---------- 清理 ----------
rm -rf "$DERIVED" "$STAGE" "$OUTPUT_DIR/$DMG_NAME"

# ---------- 构建 ----------
# xcodebuild 只负责编译，签名统一在下面用 codesign 做
echo "编译 Release…"
set +e
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  "${ARCH_ARGS[@]}" \
  clean build > "$BUILD_DIR/xcodebuild.log" 2>&1
BUILD_STATUS=$?
set -e

if [[ $BUILD_STATUS -ne 0 ]]; then
  echo "✗ 构建失败，错误摘要：" >&2
  grep -E "error:" "$BUILD_DIR/xcodebuild.log" | head -20 >&2 || tail -30 "$BUILD_DIR/xcodebuild.log" >&2
  exit 1
fi
echo "  ✓ 构建完成"

# 产物路径可能被 Build Location 改写，直接问 xcodebuild
# 用 sed 的 q 直接取第一条，避免 head 提前关闭管道触发 SIGPIPE（pipefail 下会直接失败）
TARGET_DIR="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$DERIVED" -showBuildSettings 2>/dev/null \
  | sed -n '/^ *TARGET_BUILD_DIR = /{s///;p;q;}')"
APP_PATH="$TARGET_DIR/$APP_NAME.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "✗ 找不到构建产物：$APP_PATH" >&2
  exit 1
fi
echo "  ✓ 产物：$APP_PATH"

# ---------- 补齐分发字段 ----------
PLIST="$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string $MIN_MACOS" "$PLIST"

# ---------- 签名 ----------
echo "签名 App…"
if [[ "$AD_HOC" -eq 1 || -z "$IDENTITY" ]]; then
  codesign --force --deep --options runtime --timestamp=none --sign - "$APP_PATH"
else
  codesign --force --deep --options runtime --timestamp \
    --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP_PATH"
fi
codesign --verify --strict "$APP_PATH" && echo "  ✓ 签名校验通过"

# ---------- 组装 DMG ----------
echo "组装 DMG 目录…"
mkdir -p "$STAGE"
cp -R "$APP_PATH" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/安装说明.txt" <<'TXT'
PasteKit 安装说明
================

1. 把 PasteKit.app 拖到右侧的 Applications（应用程序）文件夹。
2. 首次打开：在「应用程序」里右键点 PasteKit → 打开，再点「打开」确认。
   （也可以在「系统设置 → 隐私与安全性」页面底部点「仍要打开」。）
3. 首次运行后，在「系统设置 → 隐私与安全性 → 辅助功能」里勾选 PasteKit，
   这样按 ⏎ 才能把内容直接粘贴到当前应用；不授权也能用，只是会变成「复制到剪贴板」。
4. 默认快捷键 ⇧⌘V 呼出面板，可在 PasteKit 设置里修改。

PasteKit 完全离线运行，不联网、不上传任何剪贴板内容。
TXT

# ---------- 生成 DMG ----------
echo "生成 DMG…"
# diskutil 是 macOS 26 起的新接口，老系统退回 hdiutil
if ! diskutil image create from "$STAGE" --volumeName "$APP_NAME $VERSION" --format UDZO \
      "$OUTPUT_DIR/$DMG_NAME" > /dev/null 2>&1; then
  hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE" \
    -ov -format UDZO -fs HFS+ \
    "$OUTPUT_DIR/$DMG_NAME" > /dev/null
fi

if [[ "$AD_HOC" -eq 0 && -n "$IDENTITY" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$OUTPUT_DIR/$DMG_NAME"
fi

echo "✓ 已生成：$OUTPUT_DIR/$DMG_NAME  ($(du -h "$OUTPUT_DIR/$DMG_NAME" | cut -f1))"

# ---------- 公证 ----------
if [[ "$NOTARIZE" -eq 1 ]]; then
  if [[ "$AD_HOC" -eq 1 || -z "$IDENTITY" ]]; then
    echo "✗ 公证必须用 Developer ID 证书，ad-hoc 包无法公证。" >&2
    exit 1
  fi

  # 优先用 API Key，没有就退回钥匙串 profile
  NOTARY_ARGS=()
  if [[ -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    NOTARY_ARGS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
    echo "提交公证（API Key: $NOTARY_KEY_ID）…"
  else
    NOTARY_ARGS=(--keychain-profile "$KEYCHAIN_PROFILE")
    echo "提交公证（钥匙串 profile: $KEYCHAIN_PROFILE）…"
  fi

  xcrun notarytool submit "$OUTPUT_DIR/$DMG_NAME" "${NOTARY_ARGS[@]}" --wait
  echo "装订公证票据…"
  xcrun stapler staple "$OUTPUT_DIR/$DMG_NAME"
  xcrun stapler validate "$OUTPUT_DIR/$DMG_NAME"
  echo "✓ 公证与装订完成"
fi

# ---------- 摘要 ----------
echo
echo "架构：$(lipo -archs "$APP_PATH/Contents/MacOS/$APP_NAME" 2>/dev/null || echo unknown)"
echo "SHA-256：$(shasum -a 256 "$OUTPUT_DIR/$DMG_NAME" | awk '{print $1}')"

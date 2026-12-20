#!/usr/bin/env bash
#
# 打 Release 包并生成 DMG。
#
# 用法：./scripts/make-dmg.sh [选项]
# 帮助：./scripts/make-dmg.sh --help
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

usage() {
  cat <<'EOF'
打 Release 包并生成 DMG。

  ./scripts/make-dmg.sh                 自动挑签名身份，产物在 build/release/
  ./scripts/make-dmg.sh --ad-hoc        不签名，仅本机自测
  ./scripts/make-dmg.sh --notarize      签名后送公证
  ./scripts/make-dmg.sh --universal     arm64 + x86_64
  ./scripts/make-dmg.sh --identity "Developer ID Application: 名字 (TEAMID)"
  ./scripts/make-dmg.sh --keychain-profile PasteKitNotary
  ./scripts/make-dmg.sh --output /path

公证凭据：本机用 xcrun notarytool store-credentials PasteKitNotary ...
EOF
}

die() {
  echo "✗ $*" >&2
  exit 1
}

need_value() {
  # $1 选项名，$2 当前剩余参数个数；没有值时明确报错
  if [[ $2 -lt 2 ]]; then
    die "$1 需要一个值"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity)
      need_value "$1" $#
      IDENTITY="$2"; shift 2 ;;
    --ad-hoc)
      AD_HOC=1; shift ;;
    --notarize)
      NOTARIZE=1; shift ;;
    --universal)
      UNIVERSAL=1; shift ;;
    --keychain-profile)
      need_value "$1" $#
      KEYCHAIN_PROFILE="$2"; shift 2 ;;
    --output)
      need_value "$1" $#
      OUTPUT_DIR="$2"; shift 2 ;;
    -h|--help)
      usage
      exit 0 ;;
    *)
      echo "未知参数：$1" >&2
      exit 1 ;;
  esac
done

# --ad-hoc 包无法公证：旧脚本会在构建完成后才报错，这里提前拦下
if [[ "$AD_HOC" -eq 1 && "$NOTARIZE" -eq 1 ]]; then
  die "公证必须用 Developer ID 证书，ad-hoc 包无法公证。"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUILD_DIR="$ROOT/build/release"
DERIVED="$BUILD_DIR/DerivedData"
STAGE="$BUILD_DIR/dmg-stage"
OUTPUT_DIR="${OUTPUT_DIR:-$BUILD_DIR}"
mkdir -p "$OUTPUT_DIR"

# ---------- 版本号 ----------
# 工程文件是 JSON 格式，从 MARKETING_VERSION 取；CI 可以用环境变量覆盖
if [[ -z "${MARKETING_VERSION:-}" ]]; then
  MARKETING_VERSION="$(plutil -extract targets.0.build-settings.MARKETING_VERSION raw "$PROJECT/project.xcproj" 2>/dev/null || true)"
fi
VERSION="${MARKETING_VERSION:-1.0}"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
VOL_NAME="$APP_NAME $VERSION"

echo "$APP_NAME $VERSION (build $BUILD_NUMBER)"

# ---------- 签名身份 ----------
# CI 直接给环境变量，跳过钥匙串搜索
IDENTITIES=""
if [[ "$AD_HOC" -eq 0 ]]; then
  if [[ -z "$IDENTITY" && -n "${SIGNING_IDENTITY:-}" ]]; then
    IDENTITY="$SIGNING_IDENTITY"
  fi
  IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(printf '%s\n' "$IDENTITIES" | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | sed -n 1p)"
    if [[ -z "$IDENTITY" ]]; then
      IDENTITY="$(printf '%s\n' "$IDENTITIES" | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | sed -n 1p)"
      if [[ -n "$IDENTITY" ]]; then
        echo "! 没有 Developer ID 证书，改用开发证书：$IDENTITY"
        echo "  这个包换台 Mac 会被 Gatekeeper 拦，只适合自用。"
      fi
    fi
  fi
fi

SIGNED=0
if [[ "$AD_HOC" -eq 0 && -n "$IDENTITY" ]]; then
  SIGNED=1
fi

if [[ "$SIGNED" -eq 1 ]]; then
  echo "签名：$IDENTITY"
else
  echo "签名：ad-hoc"
fi

ARCHS="arm64"
if [[ "$UNIVERSAL" -eq 1 ]]; then
  ARCHS="arm64 x86_64"
fi
ARCH_ARGS=(ARCHS="$ARCHS" ONLY_ACTIVE_ARCH=NO)

# 身份名写错就早点报错，别等 codesign 才失败
if [[ "$SIGNED" -eq 1 ]]; then
  if ! grep -qF "$IDENTITY" <<< "$IDENTITIES"; then
    {
      echo "✗ 钥匙串里找不到签名身份："
      echo "   $IDENTITY"
      echo "   当前可用身份："
      printf '%s\n' "$IDENTITIES" | sed 's/^/     /'
    } >&2
    exit 1
  fi
fi

# ---------- 清理 ----------
rm -rf "$DERIVED" "$STAGE" "$DMG_PATH"

# ---------- 构建 ----------
# xcodebuild 只负责编译，签名统一在下面用 codesign 做
echo "编译 Release…"
if ! xcodebuild \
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
  clean build > "$BUILD_DIR/xcodebuild.log" 2>&1; then
  {
    echo "✗ 构建失败，错误摘要："
    grep -m20 -E "error:" "$BUILD_DIR/xcodebuild.log" || tail -30 "$BUILD_DIR/xcodebuild.log"
  } >&2
  exit 1
fi
echo "  ✓ 构建完成"

# 产物路径可能被 Build Location 改写，直接问 xcodebuild
TARGET_DIR="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$DERIVED" -showBuildSettings -json 2>/dev/null \
  | plutil -extract 0.buildSettings.TARGET_BUILD_DIR raw - 2>/dev/null || true)"
APP_PATH="$TARGET_DIR/$APP_NAME.app"
if [[ ! -d "$APP_PATH" ]]; then
  die "找不到构建产物：$APP_PATH"
fi
echo "  ✓ 产物：$APP_PATH"

# ---------- 补齐分发字段 ----------
PLIST="$APP_PATH/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string "$MIN_MACOS" "$PLIST"

# ---------- 签名 ----------
echo "签名 App…"
if [[ "$SIGNED" -eq 1 ]]; then
  codesign --force --options runtime --timestamp \
    --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP_PATH"
else
  codesign --force --options runtime --timestamp=none --sign - "$APP_PATH"
fi
codesign --verify --strict "$APP_PATH" && echo "  ✓ 签名校验通过"

# ---------- 组装 DMG ----------
echo "组装 DMG 目录…"
mkdir -p "$STAGE"
cp -R "$APP_PATH" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# ---------- 生成 DMG ----------
echo "生成 DMG…"
# diskutil 是 macOS 26 起的新接口，老系统退回 hdiutil
if ! diskutil image create from "$STAGE" --volumeName "$VOL_NAME" --format UDZO \
      "$DMG_PATH" > /dev/null 2>&1; then
  hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGE" \
    -ov -format UDZO -fs HFS+ \
    "$DMG_PATH" > /dev/null
fi

if [[ "$SIGNED" -eq 1 ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG_PATH"
fi

echo "✓ 已生成：$DMG_PATH  ($(du -h "$DMG_PATH" | cut -f1))"

# ---------- 公证 ----------
if [[ "$NOTARIZE" -eq 1 ]]; then
  if [[ "$SIGNED" -eq 0 ]]; then
    die "公证必须用 Developer ID 证书，ad-hoc 包无法公证。"
  fi

  # 优先用 API Key，没有就退回钥匙串 profile
  if [[ -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    NOTARY_ARGS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
    echo "提交公证（API Key: $NOTARY_KEY_ID）…"
  else
    NOTARY_ARGS=(--keychain-profile "$KEYCHAIN_PROFILE")
    echo "提交公证（钥匙串 profile: $KEYCHAIN_PROFILE）…"
  fi

  xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}" --wait
  echo "装订公证票据…"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  echo "✓ 公证与装订完成"
fi

# ---------- 摘要 ----------
SHA256SUMS="$(cd "$OUTPUT_DIR" && shasum -a 256 "$DMG_NAME")"
printf '%s\n' "$SHA256SUMS" > "$OUTPUT_DIR/SHA256SUMS.txt"

echo
echo "架构：$(lipo -archs "$APP_PATH/Contents/MacOS/$APP_NAME" 2>/dev/null || echo unknown)"
echo "SHA-256：${SHA256SUMS%% *}"

# 给 GitHub Actions 后续步骤用
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "dmg=$DMG_PATH" >> "$GITHUB_OUTPUT"
  echo "min_macos=$MIN_MACOS" >> "$GITHUB_OUTPUT"
fi

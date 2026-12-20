#!/usr/bin/env bash
#
# 在 CI 或新机器上导入 Developer ID 证书。
#
# 需要三个环境变量：
#   BUILD_CERTIFICATE_BASE64  .p12 的 base64（证书 + 私钥）
#   P12_PASSWORD              .p12 导出密码
#   KEYCHAIN_PASSWORD         临时钥匙串的密码，随机值即可
#
# 用法：IDENTITY="$(scripts/import-signing-cert.sh)"
# 进度与诊断写到 stderr，stdout 只输出选中的签名身份。
#
set -euo pipefail

: "${BUILD_CERTIFICATE_BASE64:?缺少 BUILD_CERTIFICATE_BASE64}"
: "${P12_PASSWORD:?缺少 P12_PASSWORD}"
: "${KEYCHAIN_PASSWORD:?缺少 KEYCHAIN_PASSWORD}"
: "${RUNNER_TEMP:=${TMPDIR:-/tmp}}"

KEYCHAIN_PATH="$RUNNER_TEMP/signing.keychain-db"
CERT_PATH="$RUNNER_TEMP/certificate.p12"

echo "创建临时钥匙串…" >&2
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" >&2
security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH" >&2
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" >&2

echo "导入证书…" >&2
echo -n "$BUILD_CERTIFICATE_BASE64" | base64 --decode -o "$CERT_PATH"
security import "$CERT_PATH" -P "$P12_PASSWORD" -A -t cert -f pkcs12 -k "$KEYCHAIN_PATH" >&2
security set-key-partition-list -S apple-tool:,apple:,codesign: \
  -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" > /dev/null

# 让 codesign 能找到这个钥匙串
EXISTING_KEYCHAINS=()
while IFS= read -r path; do
  if [[ -n "$path" ]]; then
    EXISTING_KEYCHAINS+=("$path")
  fi
done < <(security list-keychains -d user | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
security list-keychains -d user -s "${EXISTING_KEYCHAINS[@]}" "$KEYCHAIN_PATH" >&2
rm -f "$CERT_PATH"

# 打一下证书种类，codesign 报 "unable to build chain" 时好排查
echo "证书内容：" >&2
security find-certificate -a -c "Developer ID" -Z "$KEYCHAIN_PATH" 2>/dev/null \
  | grep -E "SHA-1|alis" | sed 's/^/   /' >&2 || true

IDENTITIES="$(security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null || true)"
echo "可用签名身份：" >&2
printf '%s\n' "$IDENTITIES" | sed 's/^/   /' >&2

SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" ]]; then
  SIGNING_IDENTITY="$(printf '%s\n' "$IDENTITIES" | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | sed -n 1p)"
fi

if [[ -z "$SIGNING_IDENTITY" ]]; then
  {
    echo
    echo "✗ 没有可用的 Developer ID Application 身份，常见原因："
    echo "   1. 导出 .p12 时只选了证书，没带私钥"
    echo "   2. 证书类型不对（比如是 Apple Development）"
    echo "   3. 缺 Apple 的中间证书（Developer ID Certification Authority）"
    echo "  在钥匙串访问里确认该身份下有私钥，导出时选中整个身份而不是单张证书。"
  } >&2
  exit 1
fi

echo "✓ 签名身份：$SIGNING_IDENTITY" >&2
# 直接执行时通过 stdout 输出给调用方；被 source 时也导出到环境，保持旧用法可用
export SIGNING_IDENTITY
printf '%s\n' "$SIGNING_IDENTITY"

#!/usr/bin/env bash
# 离线测试：不读本机钥匙串，不签真实应用，不写 /Applications。
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/install.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/msnip-install-test.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

reject() {
    if "$@" >/dev/null 2>&1; then fail "应拒绝却通过: $*"; exit 1; fi
}

[[ "$(release_version ventura-v1.5.3)" == 1.5.3 ]]
[[ "$(release_version ventura-v1.5.3-r2)" == 1.5.3 ]]
reject release_version v1.5.3
reject release_version ventura-v1.5.3-r0
reject release_version 'ventura-v1.5.3/other'
[[ "$(zip_version MSnip-v1.5.3-macOS-arm64.zip arm64)" == 1.5.3 ]]
reject zip_version MSnip-v1.5.3-macOS-x86_64.zip arm64
reject zip_version random.zip arm64

# 模拟公开 Release 网页重定向及下载，不访问网络。
(
    mkdir "$work/download"
    github_curl() {
        printf '%s\n' "$1" >> "$work/download/urls"
        case "$1" in
            https://github.com/nildeveloper/MSnip/releases/latest)
                [[ "$*" == *'-w %{url_effective}' ]] || return 1
                [[ "${MOCK_HTTP_FAIL:-0}" == 0 ]] || return 22
                printf '%s' "${MOCK_RELEASE_URL:-https://github.com/nildeveloper/MSnip/releases/tag/ventura-v1.5.3-r2}" ;;
            https://github.com/nildeveloper/MSnip/releases/download/ventura-v1.5.3-r2/SHA256SUMS.txt|https://github.com/nildeveloper/MSnip/releases/download/ventura-v1.5.3-r2/MSnip-v1.5.3-macOS-x86_64.zip|https://github.com/nildeveloper/MSnip/releases/download/ventura-v1.5.3-r2/MSnip-v1.5.3-macOS-arm64.zip)
                [[ "$2" == -o ]] || return 1
                printf 'fixture' > "$3" ;;
            *) fail "Unexpected download URL" ;;
        esac
    }
    for arch in arm64 x86_64; do
        [[ "$(download_latest "$work/download" "$arch")" == "$work/download/MSnip-v1.5.3-macOS-$arch.zip" ]]
    done
    [[ "$(wc -l < "$work/download/urls" | tr -d ' ')" == 6 ]]
    for MOCK_RELEASE_URL in \
        https://github.com/nildeveloper/MSnip/releases \
        https://github.com/nildeveloper/MSnip/releases/tag/v1.5.3 \
        https://github.com/other/MSnip/releases/tag/ventura-v1.5.3 \
        https://github.com/nildeveloper/MSnip/releases/tag/ventura-v1.5.3/other; do
        reject download_latest "$work/download" arm64
    done
    MOCK_HTTP_FAIL=1
    reject download_latest "$work/download" arm64
    [[ "$(wc -l < "$work/download/urls" | tr -d ' ')" == 11 ]]
)

# 从管道运行时没有 BASH_SOURCE 文件路径；无参数默认更新，--rebuild 须在源码仓库内。
repo="$ROOT_DIR"
(cd "$work" && cat "$repo/scripts/install.sh" | bash -s -- --help) | grep -q '默认 --latest'
if (cd "$work" && cat "$repo/scripts/install.sh" | bash -s -- --rebuild) > "$work/rebuild.log" 2>&1; then
    fail "管道模式不能重编源码"; exit 1
fi
grep -q '本地源码仓库' "$work/rebuild.log"
# 默认入口用模拟网络失败在下载阶段停止，不读取真实证书，也不会安装。
cat > "$work/pipe-env" <<'MOCK'
security() { printf '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "MSnip Local Signer"\n'; }
curl() {
    printf 'mock latest request: %s\n' "$*" >&2
    return 22
}
MOCK
if (cd "$work" && cat "$repo/scripts/install.sh" | MSNIP_SIGN_IDENTITY=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA BASH_ENV="$work/pipe-env" bash) > "$work/pipe.log" 2>&1; then
    fail "模拟下载失败未停止"; exit 1
fi
grep -q 'mock latest request:.*https://github.com/nildeveloper/MSnip/releases/latest' "$work/pipe.log"

# 模拟有效 identity 列表，不触碰实际证书或私钥。
A=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
B=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
MOCK_IDENTITIES="$(printf '  1) %s "MSnip Local Signer"\n  2) %s "Apple Development: Test"\n     2 valid identities found\n' "$A" "$B")"
security() { printf '%s\n' "$MOCK_IDENTITIES"; }
unset MSNIP_SIGN_IDENTITY
[[ "$(resolve_signing_identity)" == "$A" ]]
MSNIP_SIGN_IDENTITY="$B"
[[ "$(resolve_signing_identity)" == "$B" ]]
MSNIP_SIGN_IDENTITY="Apple Development: Test"
[[ "$(resolve_signing_identity)" == "$B" ]]
MSNIP_SIGN_IDENTITY=missing
reject resolve_signing_identity
MOCK_IDENTITIES="$(printf '  1) %s "Same Name"\n  2) %s "Same Name"\n' "$A" "$B")"
MSNIP_SIGN_IDENTITY="Same Name"
reject resolve_signing_identity
unset -f security
unset MSNIP_SIGN_IDENTITY

arch="$(host_arch)"
app="$work/MSnip.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>top.xy.msnip</string>
<key>CFBundleExecutable</key><string>MSnip</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.5.3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
# 只编译无行为的最小 Mach-O，验证布局/签名/部署目标，不执行。
printf 'int main(void){return 0;}\n' | clang -x c - -arch "$arch" -mmacosx-version-min=13.0 -o "$app/Contents/MacOS/MSnip"
codesign --force --options runtime --entitlements "$ROOT_DIR/Resources/MSnip.entitlements" --sign - "$app"
verify_app "$app" "$arch" 1.5.3
reject verify_app "$app" "$arch" 1.5.4

name="MSnip-v1.5.3-macOS-$arch.zip"
archive="$work/$name"
ditto -c -k --keepParent "$app" "$archive"
(cd "$work" && shasum -a 256 "$name" > SHA256SUMS.txt)
verify_checksum "$archive" "$work/SHA256SUMS.txt"
verify_zip_layout "$archive"
mkdir "$work/extracted"
ditto -x -k "$archive" "$work/extracted"
verify_app "$work/extracted/MSnip.app" "$arch" 1.5.3
codesign -d --entitlements - --xml "$work/extracted/MSnip.app" > "$work/fixture-entitlements.plist" 2>/dev/null
/usr/bin/plutil -lint "$work/fixture-entitlements.plist" >/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$work/fixture-entitlements.plist")" == true ]]
cat "$work/SHA256SUMS.txt" "$work/SHA256SUMS.txt" > "$work/duplicate.sha256"
reject verify_checksum "$archive" "$work/duplicate.sha256"
reject verify_checksum "$archive" "$work/missing.sha256"
printf 'changed' >> "$archive"
reject verify_checksum "$archive" "$work/SHA256SUMS.txt"
mkdir "$work/foreign"
printf 'x' > "$work/foreign/unexpected.txt"
(cd "$work/foreign" && zip -q "$work/foreign.zip" unexpected.txt)
reject verify_zip_layout "$work/foreign.zip"
ln -s Contents/MacOS/MSnip "$app/Symlink"
(cd "$work" && zip -qry "$work/symlink.zip" MSnip.app)
reject verify_zip_layout "$work/symlink.zip"
rm "$app/Symlink"

# 回滚使用纯临时目录，不会访问真实 /Applications。
(
    DEST_APP="$work/installed.app"
    STAGE_DIR="$work/stage"
    WORK_DIR="$work/install-work"
    INSTALL_COMPLETE=0
    mkdir -p "$DEST_APP" "$STAGE_DIR/Previous.app" "$WORK_DIR"
    echo old > "$STAGE_DIR/Previous.app/version"
    echo new > "$DEST_APP/version"
    trap cleanup_install EXIT
    exit 42
) || [[ $? == 42 ]]
[[ "$(cat "$work/installed.app/version")" == old && ! -e "$work/stage" ]]
echo "✓ Installer checks: identity, release tags, SHA-256, archive layout, Mach-O metadata and rollback"

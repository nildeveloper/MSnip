#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
APP_NAME="MSnip"
BUNDLE_ID="top.xy.msnip"
FORK_REPO="nildeveloper/MSnip"
DEST_APP="/Applications/$APP_NAME.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

fail() { echo "❌ $*" >&2; return 1; }

usage() {
    echo "用法: bash scripts/install.sh [--latest | --from-zip ZIP [SHA256SUMS.txt] | --rebuild]（默认 --latest）"
    echo "通过 MSNIP_SIGN_IDENTITY 指定钥匙串中唯一的有效代码签名身份（指纹或完整名称）。"
}

host_arch() {
    # Rosetta shell 下也应选择实际 Apple 芯片架构。
    if [[ "$(sysctl -in hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then
        echo arm64
    else
        case "$(uname -m)" in
            arm64|x86_64) uname -m ;;
            *) fail "不支持的本机架构" ;;
        esac
    fi
}

resolve_signing_identity() {
    local selector="${MSNIP_SIGN_IDENTITY:-MSnip Local Signer}" identities matches
    identities="$(security find-identity -v -p codesigning)" || return 1
    matches="$(printf '%s\n' "$identities" | awk -v want="$selector" '
        $1 ~ /^[0-9]+\)$/ && length($2) == 40 && $2 ~ /^[0-9A-Fa-f]+$/ {
            name = $0; sub(/^[^"]*"/, "", name); sub(/".*$/, "", name)
            if (toupper($2) == toupper(want) || name == want) print $2
        }')"
    [[ "$matches" =~ ^[0-9A-Fa-f]{40}$ ]] || {
        fail "找不到唯一有效的固定代码签名身份；请导入 P12 并设置 MSNIP_SIGN_IDENTITY（不会回退 ad-hoc）"
        return 1
    }
    printf '%s\n' "$matches"
}

release_version() {
    [[ "$1" =~ ^ventura-v([0-9]+(\.[0-9]+)*)(-r[1-9][0-9]*)?$ ]] || {
        fail "不是 Ventura 发布标签: $1"
        return 1
    }
    printf '%s\n' "${BASH_REMATCH[1]}"
}

zip_version() {
    local name="${1##*/}"
    [[ "$name" =~ ^MSnip-v([0-9]+(\.[0-9]+)*)-macOS-(arm64|x86_64)\.zip$ ]] || {
        fail "安装包文件名不符合 MSnip 发布格式: $name"
        return 1
    }
    [[ "${BASH_REMATCH[3]}" == "$2" ]] || { fail "安装包架构与本机不匹配"; return 1; }
    printf '%s\n' "${BASH_REMATCH[1]}"
}

verify_checksum() {
    local zip="$1" manifest="$2" name="${1##*/}" expected actual
    [[ -f "$zip" && -f "$manifest" ]] || { fail "缺少 ZIP 或可信 SHA-256 清单"; return 1; }
    # 必须只有一个精确文件名的记录，绝不让清单指定其他读取路径。
    expected="$(awk -v name="$name" '$2 == name {print $1}' "$manifest")"
    [[ "$expected" =~ ^[0-9A-Fa-f]{64}$ ]] || { fail "SHA-256 清单缺少唯一有效记录: $name"; return 1; }
    actual="$(shasum -a 256 "$zip" | awk '{print $1}')" || return 1
    [[ "$actual" == "$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')" ]] || {
        fail "安装包 SHA-256 校验失败"
        return 1
    }
}

verify_zip_layout() {
    local entries listing
    entries="$(unzip -Z1 "$1")" || return 1
    listing="$(unzip -Z -l "$1")" || return 1
    # 分发包只有 MSnip.app，可含 ditto 的资源元数据；拒绝逃逸路径与符号链接。
    printf '%s\n' "$entries" | awk '
        !/^(MSnip\.app(\/|$)|__MACOSX\/)/ || /(^|\/)\.\.(\/|$)/ || /\\/ {bad=1}
        END {exit bad}' || { fail "ZIP 含意外路径"; return 1; }
    printf '%s\n' "$listing" | awk '/^l[rwx-]/ {bad=1} END {exit bad}' || {
        fail "ZIP 含符号链接"
        return 1
    }
}

github_curl() {
    curl --fail --silent --show-error --location --retry 2 --connect-timeout 15 --max-time 180 \
        --proto '=https' --proto-redir '=https' "$@"
}

download_latest() {
    local dir="$1" arch="$2" root="https://github.com/$FORK_REPO" url tag version name base
    # 公开 Release 页的重定向无需 API、Token 或 gh；草稿不会被公开 latest 选中。
    url="$(github_curl "$root/releases/latest" -o /dev/null -w '%{url_effective}')" || return 1
    tag="${url#"$root/releases/tag/"}"
    [[ "$tag" != "$url" ]] || { fail "没有可用的正式 Ventura Release（草稿需先发布）"; return 1; }
    version="$(release_version "$tag")" || return 1
    name="MSnip-v$version-macOS-$arch.zip"
    base="$root/releases/download/$tag"
    github_curl "$base/SHA256SUMS.txt" -o "$dir/SHA256SUMS.txt" || return 1
    github_curl "$base/$name" -o "$dir/$name" || return 1
    printf '%s\n' "$dir/$name"
}

verify_app() {
    local app="$1" arch="$2" version="$3" plist="$1/Contents/Info.plist" bin="$1/Contents/MacOS/$APP_NAME"
    local min actual_min
    [[ -d "$app" && ! -L "$app" && -f "$plist" && -f "$bin" ]] || { fail "安装包缺少完整 App"; return 1; }
    [[ -z "$(find "$app" -type l -print -quit)" ]] || { fail "App 含符号链接"; return 1; }
    [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$plist")" == "$BUNDLE_ID" &&
       "$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$plist")" == "$APP_NAME" &&
       "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$plist")" == "$version" ]] || {
        fail "App 标识或版本不符合预期"; return 1;
    }
    [[ "$(lipo -archs "$bin")" == "$arch" ]] || { fail "Mach-O 架构不符合预期"; return 1; }
    min="$(/usr/bin/plutil -extract LSMinimumSystemVersion raw -o - "$plist")" || return 1
    actual_min="$(/usr/bin/vtool -show-build "$bin" | awk '$1 == "minos" {print $2}')" || return 1
    [[ "$min" == 13.0 && "$actual_min" == "$min" ]] || { fail "不是实际部署目标为 macOS 13.0 的构建"; return 1; }
    codesign --verify --strict "$app" || return 1
}

sign_package() {
    local app="$1" identity="$2" entitlements="$3"
    # 使用已校验的分发包自带的权限声明；不依赖本地源码版本。
    codesign -d --entitlements - --xml "$app" > "$entitlements" 2>/dev/null || return 1
    /usr/bin/plutil -lint "$entitlements" >/dev/null || return 1
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$entitlements")" == true ]] || {
        fail "安装包缺少录音 entitlement"; return 1;
    }
    codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --identifier "$BUNDLE_ID" --sign "$identity" "$app"
}

# 待签名文件、临时包、回滚副本均不写入仓库或钥匙串。
cleanup_install() {
    local status=$? preserve=0
    trap - EXIT
    if [[ -n "${STAGE_DIR:-}" && -d "$STAGE_DIR/Previous.app" && "${INSTALL_COMPLETE:-0}" != 1 ]]; then
        # 覆盖安装/打开失败时恢复旧版；若恢复本身失败，保留旧包并提示路径。
        if [[ -e "$DEST_APP" ]] && ! mv "$DEST_APP" "$STAGE_DIR/Failed.app"; then
            preserve=1
        elif ! mv "$STAGE_DIR/Previous.app" "$DEST_APP"; then
            preserve=1
        else
            echo "已恢复旧版 MSnip。" >&2
        fi
    fi
    if [[ "$preserve" == 1 ]]; then
        echo "⚠️ 无法自动恢复，旧版保留在 $STAGE_DIR/Previous.app" >&2
    elif [[ -n "${STAGE_DIR:-}" ]]; then
        rm -rf "$STAGE_DIR"
    fi
    [[ -z "${WORK_DIR:-}" ]] || rm -rf "$WORK_DIR"
    exit "$status"
}

replace_app() {
    local source="$1" arch="$2" version="$3" identity="$4" old_dr new_dr sig tries actual_identity
    sig="$(codesign -dvvv "$source" 2>&1)" || return 1
    if grep -q '^Signature=adhoc' <<< "$sig"; then fail "拒绝安装 ad-hoc 签名"; return 1; fi
    [[ ! -L "$DEST_APP" && ( ! -e "$DEST_APP" || -d "$DEST_APP" ) ]] || { fail "安装路径不是普通 App 目录"; return 1; }

    # 同一文件系统内先复制并验证，再替换；停止旧应用前不改动它。
    STAGE_DIR="$(mktemp -d "/Applications/.msnip-install.XXXXXXXX")" || return 1
    ditto "$source" "$STAGE_DIR/New.app"
    verify_app "$STAGE_DIR/New.app" "$arch" "$version"
    # 提取的仅是公开签名证书，不读取私钥；核对实际叶证书与指定身份。
    codesign -d --extract-certificates="$WORK_DIR/signer-" "$STAGE_DIR/New.app" 2>/dev/null
    actual_identity="$(shasum -a 1 "$WORK_DIR/signer-0" | awk '{print toupper($1)}')"
    [[ "$actual_identity" == "$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')" ]] || {
        fail "新 App 的签名证书与指定身份不一致"; return 1;
    }
    if [[ -d "$DEST_APP" ]]; then
        old_dr="$(codesign -dr - "$DEST_APP" 2>&1 | sed -n '/^designated =>/p' || true)"
        new_dr="$(codesign -dr - "$STAGE_DIR/New.app" 2>&1 | sed -n '/^designated =>/p' || true)"
        if [[ -z "$old_dr" || "$old_dr" != "$new_dr" ]]; then
            echo "⚠️ 签名身份可能与旧版不同，首次切换可能需要重新授权；不会自动清除权限。"
        fi
    fi
    pkill -TERM -x -u "$(id -u)" "$APP_NAME" 2>/dev/null || true
    for tries in {1..20}; do
        if ! pgrep -x -u "$(id -u)" "$APP_NAME" >/dev/null 2>&1; then break; fi
        sleep 0.1
    done
    if pgrep -x -u "$(id -u)" "$APP_NAME" >/dev/null 2>&1; then fail "旧版尚未退出，未覆盖安装"; return 1; fi

    if [[ -d "$DEST_APP" ]]; then mv "$DEST_APP" "$STAGE_DIR/Previous.app"; fi
    mv "$STAGE_DIR/New.app" "$DEST_APP"
    "$LSREGISTER" -u "$source" 2>/dev/null || true
    "$LSREGISTER" -f "$DEST_APP" 2>/dev/null || true
    open "$DEST_APP"
    INSTALL_COMPLETE=1
    echo "✅ 已安装并请求启动：$DEST_APP"
}

main() {
    local mode="${1:---latest}" arch identity zip="" manifest="" version app
    case "$mode" in
        --help|-h) usage; return 0 ;;
        --rebuild|--latest) [[ $# -le 1 ]] || { usage; return 2; } ;;
        --from-zip) [[ $# -eq 2 || $# -eq 3 ]] || { usage; return 2; } ;;
        *) usage; return 2 ;;
    esac
    if [[ "$mode" == --rebuild && ( -z "$ROOT_DIR" || ! -f "$ROOT_DIR/scripts/bundle.sh" ) ]]; then
        fail "--rebuild 仅支持本地源码仓库，请使用 --latest 或 --from-zip"
        return 1
    fi
    arch="$(host_arch)"
    identity="$(resolve_signing_identity)"
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/msnip-install.XXXXXXXX")"
    STAGE_DIR=""
    INSTALL_COMPLETE=0
    trap cleanup_install EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    if [[ "$mode" == --rebuild ]]; then
        version="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$ROOT_DIR/scripts/bundle.sh")"
        MSNIP_SIGN_IDENTITY="$identity" bash "$ROOT_DIR/scripts/bundle.sh" --arch "$arch" --local-cert
        app="$ROOT_DIR/dist/$APP_NAME.app"
        verify_app "$app" "$arch" "$version"
    else
        if [[ "$mode" == --latest ]]; then
            zip="$(download_latest "$WORK_DIR" "$arch")"
            manifest="$WORK_DIR/SHA256SUMS.txt"
        else
            # 保留调用者的相对路径，不因脚本所在目录而改变。
            zip="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
            manifest="${3:-$(dirname "$zip")/SHA256SUMS.txt}"
            if [[ $# == 2 && ! -f "$manifest" ]]; then manifest="$zip.sha256"; fi
        fi
        version="$(zip_version "$zip" "$arch")"
        verify_checksum "$zip" "$manifest"
        verify_zip_layout "$zip"
        mkdir "$WORK_DIR/unpacked"
        ditto -x -k "$zip" "$WORK_DIR/unpacked"
        app="$WORK_DIR/unpacked/$APP_NAME.app"
        verify_app "$app" "$arch" "$version"
        sign_package "$app" "$identity" "$WORK_DIR/entitlements.plist"
        verify_app "$app" "$arch" "$version"
    fi
    replace_app "$app" "$arch" "$version" "$identity"
    # 与旧安装器一致：本地构建成功安装后不保留第二个 App 副本。
    if [[ "$mode" == --rebuild ]]; then rm -rf "$app"; fi
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi

#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
RELEASE_DIR="${REPO_ROOT}/.build/release"
ARCHIVE_PATH="${RELEASE_DIR}/Markyd.xcarchive"
EXPORT_DIR="${RELEASE_DIR}/export"
DMG_STAGING_DIR="${RELEASE_DIR}/dmg-staging"
DMG_PATH="${RELEASE_DIR}/Markyd.dmg"

BUILD_DMG=0
SIGN_ADHOC="${MARKYD_SIGN_ADHOC:-0}"
USE_TIMESTAMP=1
DEV_ID_TEAM="${DEVELOPMENT_TEAM:-RB77BW6U32}"

resolve_codesign_keychain() {
    if [[ -n "${MARKYD_CODESIGN_KEYCHAIN:-}" ]]; then
        if [[ ! -f "$MARKYD_CODESIGN_KEYCHAIN" ]]; then
            echo "ERROR: MARKYD_CODESIGN_KEYCHAIN not found: $MARKYD_CODESIGN_KEYCHAIN" >&2
            exit 1
        fi
        echo "$MARKYD_CODESIGN_KEYCHAIN"
        return 0
    fi
    local pw_home
    pw_home="$(python3 -c 'import os, pwd; print(pwd.getpwuid(os.getuid()).pw_dir, end="")' 2>/dev/null || true)"
    if [[ -z "$pw_home" ]]; then
        return 0
    fi
    local db_path="${pw_home}/Library/Keychains/login.keychain-db"
    local legacy_path="${pw_home}/Library/Keychains/login.keychain"
    if [[ -f "$db_path" ]]; then
        echo "$db_path"
    elif [[ -f "$legacy_path" ]]; then
        echo "$legacy_path"
    fi
}

run_bounded() {
    local timeout_secs="$1"
    shift
    local log_file
    log_file="$(mktemp "${TMPDIR:-/tmp}/markyd-codesign.XXXXXX")"
    : > "$log_file"
    "$@" >"$log_file" 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        if (( elapsed >= timeout_secs )); then
            kill "$pid" 2>/dev/null || true
            sleep 1
            kill -9 "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            cat "$log_file" >&2 || true
            rm -f "$log_file"
            echo "ERROR: Command timed out after ${timeout_secs}s (possible Keychain prompt or network hang): $*" >&2
            return 124
        fi
        sleep 1
        elapsed=$(( elapsed + 1 ))
    done
    set +e
    wait "$pid"
    local rc=$?
    set -e
    cat "$log_file"
    rm -f "$log_file"
    return "$rc"
}

while (( $# > 0 )); do
    case "$1" in
        --dmg)
            BUILD_DMG=1
            shift
            ;;
        --adhoc)
            SIGN_ADHOC=1
            shift
            ;;
        --no-timestamp)
            USE_TIMESTAMP=0
            shift
            ;;
        --output-dir)
            RELEASE_DIR="$2"
            ARCHIVE_PATH="${RELEASE_DIR}/Markyd.xcarchive"
            EXPORT_DIR="${RELEASE_DIR}/export"
            DMG_STAGING_DIR="${RELEASE_DIR}/dmg-staging"
            DMG_PATH="${RELEASE_DIR}/Markyd.dmg"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

mkdir -p "$RELEASE_DIR" "$EXPORT_DIR"

if [[ ! -f "${REPO_ROOT}/Resources/WebBundle/index.html" ]]; then
    make -C "$REPO_ROOT" web-bundle
fi

if [[ ! -d "${REPO_ROOT}/Markyd.xcodeproj" ]]; then
    make -C "$REPO_ROOT" generate
fi

SIGN_FLAGS=()
KEYCHAIN_ARGS=()
SIGN_KEYCHAIN=""
ARCHIVE_XCODE_ARGS=()
if [[ "$SIGN_ADHOC" == "1" ]]; then
    SIGN_IDENTITY="-"
    ARCHIVE_XCODE_ARGS=(
        CODE_SIGN_STYLE=Manual
        CODE_SIGN_IDENTITY="-"
        CODE_SIGNING_ALLOWED=YES
        ENABLE_HARDENED_RUNTIME=NO
    )
    echo "==> Using ad-hoc signing (--adhoc / MARKYD_SIGN_ADHOC=1)"
else
    SIGN_KEYCHAIN="$(resolve_codesign_keychain)"
    FIND_IDENTITY_ARGS=(-v -p codesigning)
    if [[ -n "$SIGN_KEYCHAIN" ]]; then
        FIND_IDENTITY_ARGS+=("$SIGN_KEYCHAIN")
        KEYCHAIN_ARGS=(--keychain "$SIGN_KEYCHAIN")
    fi
    SIGN_IDENTITY="${MARKYD_SIGNING_IDENTITY:-}"
    if [[ -z "$SIGN_IDENTITY" ]]; then
        SIGN_IDENTITY="$(security find-identity "${FIND_IDENTITY_ARGS[@]}" | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
    fi
    if [[ -z "$SIGN_IDENTITY" ]]; then
        echo "ERROR: No 'Developer ID Application' identity found in keychain${SIGN_KEYCHAIN:+ ($SIGN_KEYCHAIN)}. Pass --adhoc for local test archive." >&2
        exit 1
    fi
    SIGN_FLAGS=(--options runtime)
    if [[ "$USE_TIMESTAMP" == "1" ]]; then
        SIGN_FLAGS+=(--timestamp)
    else
        SIGN_FLAGS+=(--timestamp=none)
    fi
    ARCHIVE_XCODE_ARGS=(
        DEVELOPMENT_TEAM="$DEV_ID_TEAM"
        CODE_SIGN_STYLE=Manual
        CODE_SIGN_IDENTITY="$SIGN_IDENTITY"
        OTHER_CODE_SIGN_FLAGS="--options runtime $( [[ "$USE_TIMESTAMP" == "1" ]] && echo '--timestamp' || echo '--timestamp=none' )"
    )
    echo "==> Signing Release build with Developer ID: $SIGN_IDENTITY${SIGN_KEYCHAIN:+ (keychain: $SIGN_KEYCHAIN)}"
fi

echo "==> Archiving Release build into $ARCHIVE_PATH"
rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

xcodebuild archive \
    -project "${REPO_ROOT}/Markyd.xcodeproj" \
    -scheme Markyd \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    -derivedDataPath "${REPO_ROOT}/.build/DerivedData-Release" \
    "${ARCHIVE_XCODE_ARGS[@]}"

APP_ARCHIVE_SOURCE="${ARCHIVE_PATH}/Products/Applications/Markyd.app"
if [[ ! -d "$APP_ARCHIVE_SOURCE" ]]; then
    echo "ERROR: Archived Markyd.app not found at $APP_ARCHIVE_SOURCE" >&2
    exit 1
fi

APP_PATH="${EXPORT_DIR}/Markyd.app"
ditto "$APP_ARCHIVE_SOURCE" "$APP_PATH"

echo "==> Verifying offline WebBundle in Release bundle"
WEBBUNDLE_INDEX="${APP_PATH}/Contents/Resources/WebBundle/index.html"
if [[ ! -f "$WEBBUNDLE_INDEX" ]]; then
    echo "ERROR: Missing offline WebBundle inside Release bundle ($WEBBUNDLE_INDEX)" >&2
    exit 1
fi

echo "==> Verifying Markyd and markyd-cli are distinct binaries (APFS collision guard)"
APP_BIN="${APP_PATH}/Contents/MacOS/Markyd"
CLI_BIN="${APP_PATH}/Contents/MacOS/markyd-cli"
if [[ ! -f "$APP_BIN" || ! -f "$CLI_BIN" ]]; then
    echo "ERROR: Missing expected executables ($APP_BIN or $CLI_BIN)" >&2
    exit 1
fi
APP_INODE="$(stat -f %i "$APP_BIN")"
CLI_INODE="$(stat -f %i "$CLI_BIN")"
if [[ "$APP_INODE" == "$CLI_INODE" ]]; then
    echo "ERROR: $APP_BIN and $CLI_BIN share inode $APP_INODE (case-insensitive overwrite)!" >&2
    exit 1
fi

echo "==> Enforcing inside-out code signing & Hardened Runtime"
sign_item() {
    local target="$1"
    shift
    run_bounded 180 codesign --force --sign "$SIGN_IDENTITY" "${KEYCHAIN_ARGS[@]}" "${SIGN_FLAGS[@]}" "$@" "$target"
}

CORE_FW="${APP_PATH}/Contents/Frameworks/MarkydCore.framework"
CLI_PATH="${APP_PATH}/Contents/MacOS/markyd-cli"
QL_EXT="${APP_PATH}/Contents/PlugIns/MarkydQuickLook.appex"

[[ -d "$CORE_FW" ]] && sign_item "$CORE_FW"
[[ -f "$CLI_PATH" ]] && sign_item "$CLI_PATH" --identifier "com.bitwarehouse.markyd.cli"
[[ -d "$QL_EXT" ]] && sign_item "$QL_EXT" --entitlements "${REPO_ROOT}/Resources/MarkydQuickLook.entitlements"
sign_item "$APP_PATH" --entitlements "${REPO_ROOT}/Resources/Markyd.entitlements"

echo "==> Verifying strict signatures & Release entitlements"
for item in "$CORE_FW" "$CLI_PATH" "$QL_EXT" "$APP_PATH"; do
    if [[ -e "$item" ]]; then
        codesign --verify --deep --strict --verbose=2 "$item"
    fi
done

ENTITLEMENTS_DUMP="$(codesign -d --entitlements :- "$APP_PATH" 2>&1 || true)"
if echo "$ENTITLEMENTS_DUMP" | grep -q "com.apple.security.get-task-allow"; then
    echo "ERROR: Release Markyd.app unexpectedly carries com.apple.security.get-task-allow!" >&2
    exit 1
fi

if (( BUILD_DMG == 1 )); then
    echo "==> Packaging DMG at $DMG_PATH"
    rm -rf "$DMG_STAGING_DIR" "$DMG_PATH"
    mkdir -p "$DMG_STAGING_DIR"
    ditto "$APP_PATH" "${DMG_STAGING_DIR}/Markyd.app"
    ln -s /Applications "${DMG_STAGING_DIR}/Applications"

    hdiutil create \
        -volname "Markyd" \
        -srcfolder "$DMG_STAGING_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH"

    if [[ "$SIGN_ADHOC" != "1" ]]; then
        DMG_TS_FLAG="$( [[ "$USE_TIMESTAMP" == "1" ]] && echo '--timestamp' || echo '--timestamp=none' )"
        run_bounded 180 codesign --force --sign "$SIGN_IDENTITY" "${KEYCHAIN_ARGS[@]}" "$DMG_TS_FLAG" "$DMG_PATH"
    fi
    hdiutil verify "$DMG_PATH"
    echo "==> DMG ready: $DMG_PATH"
fi

echo "==> Release archive complete: $ARCHIVE_PATH (exported app: $APP_PATH)"

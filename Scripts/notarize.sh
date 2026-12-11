#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
RELEASE_DIR="${REPO_ROOT}/.build/release"
APP_PATH="${RELEASE_DIR}/export/Markyd.app"
DMG_PATH="${RELEASE_DIR}/Markyd.dmg"
DEFAULT_KEYCHAIN_PROFILE="markyd-notary"

DRY_RUN=0
CLI_SUBMIT=0
EXPLICIT_PROFILE=""
TARGET_ARTIFACT=""

while (( $# > 0 )); do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --submit)
            CLI_SUBMIT=1
            shift
            ;;
        --artifact)
            TARGET_ARTIFACT="$2"
            shift 2
            ;;
        --profile)
            EXPLICIT_PROFILE="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'EOF'
Usage: Scripts/notarize.sh [--dry-run] [--submit] [--artifact <path>] [--profile <name>]

Credential priority:
  1. --profile <name> or MARKYD_NOTARY_PROFILE
  2. Default keychain profile 'markyd-notary' (auto-detected if present)
  3. App Store Connect API key from .asc.env or environment:
     ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH
     (or APPLE_API_KEY_ID / APPLE_API_KEY_ISSUER_ID / APPLE_API_KEY_PATH)

Live Apple submission requires MARKYD_NOTARY_SUBMIT=1 or --submit.
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

if [[ -f "${REPO_ROOT}/.asc.env" ]]; then
    set -a
    source "${REPO_ROOT}/.asc.env"
    set +a
fi

SUBMIT_OPT_IN="${MARKYD_NOTARY_SUBMIT:-0}"
if (( CLI_SUBMIT == 1 )); then
    SUBMIT_OPT_IN=1
fi
NOTARY_PROFILE="${EXPLICIT_PROFILE:-${MARKYD_NOTARY_PROFILE:-}}"

resolve_pw_home() {
    python3 -c 'import os, pwd; print(pwd.getpwuid(os.getuid()).pw_dir, end="")' 2>/dev/null || true
}

resolve_codesign_keychain() {
    if [[ -n "${MARKYD_CODESIGN_KEYCHAIN:-}" ]]; then
        echo "$MARKYD_CODESIGN_KEYCHAIN"
        return 0
    fi
    local pw_home
    pw_home="$(resolve_pw_home)"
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

run_probe_timeout() {
    local timeout_secs="$1"
    shift
    "$@" >/dev/null 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        if (( elapsed >= timeout_secs )); then
            kill "$pid" 2>/dev/null || true
            sleep 1
            kill -9 "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            return 124
        fi
        sleep 1
        elapsed=$(( elapsed + 1 ))
    done
    set +e
    wait "$pid"
    local rc=$?
    set -e
    return "$rc"
}

if [[ -z "$TARGET_ARTIFACT" ]]; then
    if [[ -f "$DMG_PATH" ]]; then
        TARGET_ARTIFACT="$DMG_PATH"
    elif [[ -d "$APP_PATH" ]]; then
        TARGET_ARTIFACT="$APP_PATH"
    else
        echo "ERROR: Neither $DMG_PATH nor $APP_PATH exists. Run 'make archive' or 'make dmg' first." >&2
        exit 1
    fi
fi

if (( DRY_RUN == 0 )) && [[ "$SUBMIT_OPT_IN" != "1" ]]; then
    echo "ERROR: Refusing live Apple notarization without MARKYD_NOTARY_SUBMIT=1 (or --submit). No contact was made with Apple." >&2
    exit 1
fi

echo "==> Target artifact for notarization: $TARGET_ARTIFACT"
xcrun notarytool --version >/dev/null
xcrun stapler --version >/dev/null 2>&1 || true

if [[ -d "$APP_PATH" ]]; then
    codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi
if [[ -f "$DMG_PATH" ]]; then
    hdiutil verify "$DMG_PATH" >/dev/null
fi

NOTARY_KEYCHAIN="$(resolve_codesign_keychain)"
KEYCHAIN_ARGS=()
if [[ -n "$NOTARY_KEYCHAIN" && -f "$NOTARY_KEYCHAIN" ]]; then
    KEYCHAIN_ARGS=(--keychain "$NOTARY_KEYCHAIN")
fi

CRED_MODE="unconfigured"
CRED_ARGS=()
REDACT_CRED_DISPLAY=()

if [[ -n "$NOTARY_PROFILE" ]]; then
    CRED_MODE="keychain profile '${NOTARY_PROFILE}'"
    CRED_ARGS=(--keychain-profile "$NOTARY_PROFILE" "${KEYCHAIN_ARGS[@]}")
    REDACT_CRED_DISPLAY=(--keychain-profile "$NOTARY_PROFILE" "${KEYCHAIN_ARGS[@]}")
elif run_probe_timeout 10 xcrun notarytool history --keychain-profile "$DEFAULT_KEYCHAIN_PROFILE" "${KEYCHAIN_ARGS[@]}"; then
    NOTARY_PROFILE="$DEFAULT_KEYCHAIN_PROFILE"
    CRED_MODE="auto-detected keychain profile '${DEFAULT_KEYCHAIN_PROFILE}'"
    CRED_ARGS=(--keychain-profile "$DEFAULT_KEYCHAIN_PROFILE" "${KEYCHAIN_ARGS[@]}")
    REDACT_CRED_DISPLAY=(--keychain-profile "$DEFAULT_KEYCHAIN_PROFILE" "${KEYCHAIN_ARGS[@]}")
else
    PW_HOME="$(resolve_pw_home)"
    BASE_HOME="${PW_HOME:-${HOME:-}}"
    API_KEY_PATH="${ASC_KEY_PATH:-${APPLE_API_KEY_PATH:-}}"
    if [[ -n "$BASE_HOME" && "$API_KEY_PATH" == "~/"* ]]; then
        API_KEY_PATH="${BASE_HOME}/${API_KEY_PATH#\~/}"
    fi
    API_KEY_ID="${ASC_KEY_ID:-${APPLE_API_KEY_ID:-}}"
    API_ISSUER_ID="${ASC_ISSUER_ID:-${APPLE_API_KEY_ISSUER_ID:-}}"

    if [[ -n "$API_KEY_PATH" && -n "$API_KEY_ID" && -n "$API_ISSUER_ID" ]]; then
        if [[ ! -f "$API_KEY_PATH" ]]; then
            echo "ERROR: App Store Connect key file not found at configured API key path." >&2
            exit 1
        fi
        CRED_MODE="App Store Connect API key (ASC_KEY_* / APPLE_API_KEY_*)"
        CRED_ARGS=(--key "$API_KEY_PATH" --key-id "$API_KEY_ID" --issuer "$API_ISSUER_ID")
        REDACT_CRED_DISPLAY=(--key "<configured>" --key-id "<configured>" --issuer "<configured>")
    fi
fi

if (( DRY_RUN == 1 )); then
    SUBMIT_PATH_DISPLAY="$TARGET_ARTIFACT"
    if [[ -d "$TARGET_ARTIFACT" && "$TARGET_ARTIFACT" == *.app ]]; then
        SUBMIT_PATH_DISPLAY="${RELEASE_DIR}/Markyd-notarize.zip"
    fi
    GATE_STATUS="blocked (set MARKYD_NOTARY_SUBMIT=1 or pass --submit for live Apple submit)"
    if [[ "$SUBMIT_OPT_IN" == "1" ]]; then
        GATE_STATUS="open (MARKYD_NOTARY_SUBMIT=1)"
    fi

    echo "==> Dry run validated:"
    echo "    notarytool:  available ($(xcrun --find notarytool))"
    echo "    stapler:     available ($(xcrun --find stapler))"
    echo "    keychain:    ${NOTARY_KEYCHAIN:-<system default>}"
    echo "    credentials: ${CRED_MODE}"
    echo "    submit gate: ${GATE_STATUS}"
    if (( ${#REDACT_CRED_DISPLAY[@]} > 0 )); then
        echo "    planned:     xcrun notarytool submit \"$SUBMIT_PATH_DISPLAY\" ${REDACT_CRED_DISPLAY[*]} --wait"
    else
        echo "    planned:     xcrun notarytool submit \"$SUBMIT_PATH_DISPLAY\" --keychain-profile \"<profile>\" --wait"
    fi
    echo "                 xcrun stapler staple \"$TARGET_ARTIFACT\""
    echo "                 xcrun stapler validate \"$TARGET_ARTIFACT\""
    exit 0
fi

if (( ${#CRED_ARGS[@]} == 0 )); then
    echo "ERROR: Notarization credentials missing. Store keychain profile '${DEFAULT_KEYCHAIN_PROFILE}' (or pass --profile / MARKYD_NOTARY_PROFILE), or set ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH (or APPLE_API_KEY_*) in .asc.env." >&2
    exit 1
fi

SUBMIT_PATH="$TARGET_ARTIFACT"
TMP_ZIP=""
if [[ -d "$TARGET_ARTIFACT" && "$TARGET_ARTIFACT" == *.app ]]; then
    TMP_ZIP="${RELEASE_DIR}/Markyd-notarize.zip"
    rm -f "$TMP_ZIP"
    ditto -c -k --keepParent "$TARGET_ARTIFACT" "$TMP_ZIP"
    SUBMIT_PATH="$TMP_ZIP"
fi

mkdir -p "$RELEASE_DIR"
NT_LOG="${RELEASE_DIR}/notarytool-submit.log"
: > "$NT_LOG"

echo "==> Submitting $SUBMIT_PATH to Apple Notary service (${CRED_MODE})"
xcrun notarytool submit "$SUBMIT_PATH" "${CRED_ARGS[@]}" --wait >"$NT_LOG" 2>&1 &
NPID=$!
ELAPSED=0
while kill -0 "$NPID" 2>/dev/null; do
    if [[ ! -s "$NT_LOG" ]] && (( ELAPSED >= 180 )); then
        kill "$NPID" 2>/dev/null || true
        sleep 1
        kill -9 "$NPID" 2>/dev/null || true
        wait "$NPID" 2>/dev/null || true
        echo "ERROR: notarytool produced no output for 180s (possible Keychain prompt or network hang); stopped." >&2
        [[ -n "$TMP_ZIP" ]] && rm -f "$TMP_ZIP"
        exit 124
    fi
    if (( ELAPSED >= 1200 )); then
        kill "$NPID" 2>/dev/null || true
        sleep 1
        kill -9 "$NPID" 2>/dev/null || true
        wait "$NPID" 2>/dev/null || true
        cat "$NT_LOG" >&2 || true
        echo "ERROR: notarytool exceeded 20 minutes; stopped (log: $NT_LOG)." >&2
        [[ -n "$TMP_ZIP" ]] && rm -f "$TMP_ZIP"
        exit 124
    fi
    sleep 5
    (( ELAPSED += 5 ))
done

set +e
wait "$NPID"
SUBMIT_RC=$?
set -e
cat "$NT_LOG"

if [[ -n "$TMP_ZIP" ]]; then
    rm -f "$TMP_ZIP"
fi

if (( SUBMIT_RC != 0 )); then
    echo "ERROR: notarytool submit failed (exit ${SUBMIT_RC}). Staple was not run." >&2
    exit "$SUBMIT_RC"
fi

echo "==> Stapling notarization ticket to $TARGET_ARTIFACT"
xcrun stapler staple "$TARGET_ARTIFACT"
xcrun stapler validate "$TARGET_ARTIFACT"

if [[ "$TARGET_ARTIFACT" == *.dmg ]]; then
    spctl -a -t open --context context:primary-signature -vv "$TARGET_ARTIFACT" || true
elif [[ -d "$APP_PATH" ]]; then
    spctl -a -vvv -t exec "$APP_PATH" || true
fi

echo "==> Notarization and stapling succeeded for $TARGET_ARTIFACT"

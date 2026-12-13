#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
OUT_DIR="${REPO_ROOT}/.build/screenshots"
USE_DOCS=0

while (( $# > 0 )); do
    case "$1" in
        --docs)
            USE_DOCS=1
            OUT_DIR="${REPO_ROOT}/docs/screenshots"
            shift
            ;;
        --out-dir)
            OUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'EOF'
Usage: Scripts/capture-screenshots.sh [--docs] [--out-dir <path>]

Builds Debug Markyd.app, opens Samples/showcase.md and Samples/architecture.mmd,
and captures window screenshots via screencapture into .build/screenshots
(or docs/screenshots when --docs is passed).
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

mkdir -p "$OUT_DIR"
cd "$REPO_ROOT"

echo "==> Building Debug Markyd.app"
make build

APP_BIN="${REPO_ROOT}/.build/DerivedData/Build/Products/Debug/Markyd.app"
EXEC_BIN="${APP_BIN}/Contents/MacOS/Markyd"

find_markyd_window_id() {
    swift -e '
import CoreGraphics
import Foundation
let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    exit(1)
}
for win in list {
    let owner = win[kCGWindowOwnerName as String] as? String ?? ""
    let layer = win[kCGWindowLayer as String] as? Int ?? -1
    if owner == "Markyd" && layer == 0, let wid = win[kCGWindowNumber as String] as? Int {
        print(wid)
        exit(0)
    }
}
exit(1)
' 2>/dev/null || true
}

capture_sample() {
    local sample_path="$1"
    local out_file="$2"

    pkill -x Markyd 2>/dev/null || true
    sleep 0.5

    "$EXEC_BIN" -ApplePersistenceIgnoreState YES --open "$sample_path" >/dev/null 2>&1 &
    local app_pid=$!

    local wid=""
    local tries=0
    while [[ -z "$wid" ]] && (( tries < 20 )); do
        sleep 0.5
        wid="$(find_markyd_window_id)"
        tries=$(( tries + 1 ))
    done

    if [[ -z "$wid" ]]; then
        kill "$app_pid" 2>/dev/null || true
        echo "ERROR: Could not find on-screen Markyd window for $sample_path" >&2
        return 1
    fi

    sleep 2.0
    screencapture -x -o -l "$wid" "$out_file"
    echo "Captured $out_file (window $wid)"

    kill "$app_pid" 2>/dev/null || true
    wait "$app_pid" 2>/dev/null || true
}

capture_sample "${REPO_ROOT}/Samples/showcase.md" "${OUT_DIR}/showcase.png"
capture_sample "${REPO_ROOT}/Samples/architecture.mmd" "${OUT_DIR}/mermaid-stage.png"

echo "==> Screenshots saved in $OUT_DIR"

#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
AUDIT_ONLY=0

if [[ "${1:-}" == "--audit-only" ]]; then
    AUDIT_ONLY=1
fi

cd "$REPO_ROOT"

run_audit() {
    echo "==> Checking shell scripts and Info.plist"
    zsh -n Scripts/*.sh
    plutil -lint Resources/Info.plist >/dev/null
    plutil -lint Resources/MarkydQuickLook-Info.plist >/dev/null

    echo "==> Checking project.yml target name uniqueness (case-insensitive)"
    python3 - <<'PY'
import re, sys

in_targets = False
seen = {}
with open("project.yml", "r", encoding="utf-8") as f:
    for lineno, line in enumerate(f, 1):
        if re.match(r"^targets:\s*$", line):
            in_targets = True
            continue
        if in_targets and re.match(r"^[a-zA-Z0-9_-]+:\s*$", line):
            in_targets = False
            continue
        if in_targets:
            m = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
            if m:
                name = m.group(1)
                low = name.lower()
                if low in seen:
                    print(f"ERROR: Case-insensitive target collision in project.yml: {seen[low]} vs {name} (line {lineno})", file=sys.stderr)
                    sys.exit(1)
                seen[low] = name
print(f"Verified {len(seen)} unique target names in project.yml")
PY

    echo "==> Checking Sources/MarkydApp for unwrapped MarkydBridge evaluateJavaScript calls"
    python3 - <<'PY'
import glob, re, sys

bad = []
for path in sorted(glob.glob("Sources/MarkydApp/**/*.swift", recursive=True)):
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    for m in re.finditer(r'evaluateJavaScript\(([^)]*)\)', text, re.DOTALL):
        arg = m.group(1)
        if "MarkydBridge" in arg and "void(" not in arg:
            line = text.count("\n", 0, m.start()) + 1
            bad.append(f"{path}:{line}")
    for lineno, line in enumerate(text.splitlines(), 1):
        if '"window.MarkydBridge' in line and 'void(' not in line:
            bad.append(f"{path}:{lineno}")
if bad:
    print("ERROR: Unwrapped MarkydBridge evaluateJavaScript call(s) missing void(...):", ", ".join(bad), file=sys.stderr)
    sys.exit(1)
print("All MarkydBridge evaluateJavaScript calls wrapped cleanly")
PY

    echo "==> Running leak & hygiene scan"
    if [[ -f ".asc.env" ]]; then
        git check-ignore -q .asc.env || {
            echo "ERROR: .asc.env exists but is NOT gitignored!" >&2
            exit 1
        }
    fi

    local leak_pattern='grokenspiel|/Users/mwirges|BEGIN .*PRIVATE|ghp_|gho_|AKIA'
    local hits=""
    hits="$(git grep -nE "$leak_pattern" -- \
        ':!Resources/WebBundle/*' \
        ':!WebRenderer/package-lock.json' \
        ':!Scripts/check.sh' \
        ':!.githooks/*' \
        ':!.github/workflows/ci.yml' || true)"
    if [[ -n "$hits" ]]; then
        echo "ERROR: Sensitive or local reference found in tracked files:" >&2
        echo "$hits" >&2
        exit 1
    fi
    echo "Leak & hygiene scan passed"
}

run_audit

if (( AUDIT_ONLY == 1 )); then
    exit 0
fi

echo "==> Building and typechecking WebRenderer bundle"
./Scripts/build-web-bundle.sh

echo "==> Generating Xcode project & running MarkydCoreTests"
make generate
make test

echo "==> All checks passed!"

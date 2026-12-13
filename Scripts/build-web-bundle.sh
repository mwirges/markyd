#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
WEB_DIR="${REPO_ROOT}/WebRenderer"

if [[ ! -d "$WEB_DIR" ]]; then
    echo "ERROR: WebRenderer directory not found at $WEB_DIR" >&2
    exit 1
fi

cd "$WEB_DIR"

if [[ ! -d "${WEB_DIR}/node_modules" || "${1:-}" == "--install" ]]; then
    echo "==> Installing WebRenderer dependencies (npm install)"
    npm install
fi

echo "==> Typechecking WebRenderer (npm run typecheck)"
npm run typecheck

echo "==> Building offline WebBundle via esbuild (node build.mjs)"
node build.mjs

echo "==> WebBundle built at ${REPO_ROOT}/Resources/WebBundle"

# CLAUDE.md

macOS 26 (`arm64`, Swift 6.0 `SWIFT_STRICT_CONCURRENCY: complete`) Liquid Glass Markdown, MultiMarkdown, and Mermaid viewer.

## Context Pointers

- **Targets & schemes**: `project.yml` — when editing targets/sources, update `project.yml` and run `make generate` (`Markyd.xcodeproj` is generated and gitignored).
- **Build, test & guardrails**: `Makefile` (`make help` lists targets; run `make check` before finishing changes, `make install-hooks` to enable `.githooks`).
- **Offline web bridge**: `WebRenderer/src/main.ts` — owns `window.MarkydBridge` and `webkit.messageHandlers.markyd`; rebuild `Resources/WebBundle/` from `WebRenderer/` via `make web-bundle` (do not hand-edit `Resources/WebBundle/`).
- **Release & signing**: `Scripts/archive-release.sh` — inside-out Developer ID Hardened Runtime signing (`MarkydCore.framework` -> `Contents/MacOS/markyd-cli` -> `Markyd.app`) and DMG packaging (`make dmg`).
- **Notarization**: `Scripts/notarize.sh` — defaults to keychain profile `markyd-notary` or `.asc.env`.

## Invariants & Gotchas

- **Case-insensitive APFS naming**: Keep CLI target named `MarkydCLI` with `PRODUCT_NAME: markyd-cli` (`Contents/MacOS/markyd-cli`, symlinked as `markyd`) so it never collides with `Markyd` (`Contents/MacOS/Markyd`).
- **Async JS bridge return value**: Wrap every `WKWebView.evaluateJavaScript` call to `window.MarkydBridge` in `void(...); true;` — `MarkydBridge` methods are `async` and return a `Promise`, which WebKit rejects as an unsupported return type.
- **Notarization safety gate**: Live Apple submission refuses to run unless `MARKYD_NOTARY_SUBMIT=1` or `--submit` is set (`./Scripts/notarize.sh --dry-run` validates locally).
- **WebKit diagnostics**: Set `MARKYD_DEBUG_LOG=1` (and optionally `MARKYD_LOG_FILE`) to tee JS `console.error`, `renderError`, and `evaluateJavaScript` errors to stderr.

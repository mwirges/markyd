# CLAUDE.md

Guidance for coding agents working in the Markyd repository.

## Project Overview

Markyd is a native macOS 26 (`arm64`, Swift 6.0 with `SWIFT_STRICT_CONCURRENCY: complete`) Liquid Glass Markdown, MultiMarkdown, and Mermaid viewer.

- **Bundle ID**: `com.bitwarehouse.markyd` (Team `RB77BW6U32`)
- **Targets** (defined in `project.yml`, generated via `xcodegen generate`):
  - `MarkydCore` (`framework`, `com.bitwarehouse.markyd.core`) — `Sources/MarkydCore/`
  - `MarkydCLI` (`tool`, binary `markyd-cli`, `com.bitwarehouse.markyd.cli`) — `Sources/MarkydCLI/`
  - `Markyd` (`application`, `com.bitwarehouse.markyd`) — `Sources/MarkydApp/` + `Resources/Assets.xcassets` + `Resources/WebBundle`
  - `MarkydCoreTests` (`bundle.unit-test`) — `Tests/MarkydCoreTests/`
  - `MarkydUITests` (`bundle.ui-testing`) — `Tests/MarkydUITests/`

## Architecture & Key Contracts

### 1. Core Models & Services (`Sources/MarkydCore/`)
- `DocumentKind`: `.markdown`, `.mermaid`, `.multiMarkdown`. `DocumentKind.detect(url:content:)` disambiguates `.mmd` files by stripping leading whitespace, `%%` comments, and `--- ... ---` YAML blocks before matching Mermaid diagram headers.
- `ThemePreset`: 6 built-in themes (`liquid-glass`, `frosted-paper`, `obsidian-frost`, `nord-glass`, `solarized-mist`, `tokyo-crystal`), paired with `AppearanceMode` (`system`, `light`, `dark`) and `GlassIntensity` (`subtle`: `0.45`, `balanced`: `0.72`, `vivid`: `0.90`).
- `LocalAssetSchemeHandler`: `WKURLSchemeHandler` serving `markyd-app://bundle/...` strictly inside `Resources/WebBundle` and `markyd-local://doc/<token>/<path>` strictly from the registered document's resolved local paths (transcoding `.heic`/`.heif`/`.tiff` via `ImageIO`). Rejects path traversal outside `webBundleURL`.
- `FileWatcher`: `DispatchSourceFileSystemObject` watcher with 80ms debounce and parent-directory fallback for atomic rename-replace saves.
- `CLIProtocol`: IPC requests written to `~/Library/Caches/com.bitwarehouse.markyd/ipc/` and opened via `markyd://open?req=<uuid>`; `--wait` uses a sentinel file cleared when the tab/window closes.

### 2. Offline Web Renderer (`WebRenderer/` -> `Resources/WebBundle/`)
- Bundled offline with `esbuild` via `./Scripts/build-web-bundle.sh` (`node build.mjs`).
- Must contain **zero** external runtime script/stylesheet/font URLs.
- Strict CSP in `index.html`: `default-src 'none'; script-src markyd-app:; style-src markyd-app: 'unsafe-inline'; font-src markyd-app: data:; img-src 'self' markyd-app: markyd-local: data: blob: https:; connect-src 'none';`.
- Bridge contract:
  - Swift -> JS (`window.MarkydBridge`): `renderDocument(payload)`, `applyTheme(opts)`, `scrollToHeading(id)`, `findInPage(query, forward)`, `clearFind()`, `getRenderedHTML()`, `extractMermaidSVGs()`.
  - JS -> Swift (`window.webkit.messageHandlers.markyd.postMessage`): `ready`, `tocUpdated`, `activeHeadingChanged`, `openLink`, `findResults`, `renderError`.

### 3. Native Shell (`Sources/MarkydApp/`)
- All UI/state classes are `@MainActor` (Swift 6 strict concurrency).
- Transparent `NSWindow` + `NSVisualEffectView` / `NSGlassEffectView` / SwiftUI `.glassEffect()` shell with shared `WKProcessPool` and `WKWebsiteDataStore.nonPersistent()`.
- Menu commands & shortcuts: `⌘K` Quick File Picker, `⌘⇧P` Command Palette, `⌘O` Open, `⇧⌘O` Open Folder, `⌘R` Reload, `⌘W` Close Tab, `⇧⌘[` / `⇧⌘]` Prev/Next Tab, `⌥⌘S` Toggle Sidebar, `⇧⌘T` Toggle Outline, `⌘F` Find, `⌘G` / `⇧⌘G` Find Next/Prev, `⌘+` / `⌘-` / `⌘0` Zoom, plus `hjkl`/arrow/`gg`/`G`/`[`/`]`/`/` document navigation.

## Common Commands

```bash
make web-bundle       # Install npm deps if missing & bundle WebRenderer -> Resources/WebBundle
make generate         # Regenerate Markyd.xcodeproj via xcodegen
make build            # Build Markyd.app + markyd CLI (Debug)
make test             # Run headless MarkydCoreTests via xctest
make test-ui          # Run MarkydUITests under caffeinate
make install-cli      # Symlink Debug markyd CLI to ~/.local/bin/markyd
make archive          # Hardened Runtime Developer ID Release archive
make dmg              # Signed Release DMG (.build/release/Markyd.dmg)
./Scripts/archive-release.sh --adhoc --dmg   # Local ad-hoc Release DMG check
./Scripts/notarize.sh --dry-run              # Dry-run notarization check
make clean            # Remove .build, DerivedData, and Markyd.xcodeproj
```

## Signing & Entitlements Rules

- `Markyd.xcodeproj` is generated from `project.yml` and gitignored. Always edit `project.yml` rather than `.pbxproj`.
- Release builds must use `Resources/Markyd.entitlements` (no `com.apple.security.get-task-allow`), signed inside-out (`MarkydCore.framework` -> `Contents/MacOS/markyd-cli` -> `Markyd.app`) with `--options runtime --timestamp`.
- Notarization defaults to keychain profile `markyd-notary` or `.asc.env` fallback, and refuses live Apple submission unless `MARKYD_NOTARY_SUBMIT=1` or `--submit` is passed.

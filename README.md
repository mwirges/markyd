<p align="center">
  <img src="docs/assets/markyd-icon.png" width="128" height="128" alt="Markyd Icon" />
</p>

<h1 align="center">Markyd</h1>

<p align="center">
  Native macOS 26 (Tahoe) Liquid Glass viewer for <strong>Markdown</strong>, <strong>MultiMarkdown</strong>, and <strong>Mermaid</strong> diagrams.
</p>

Markyd pairs a translucent SwiftUI + AppKit shell with a 100% offline `WKWebView` rendering pipeline (`markdown-it`, `highlight.js`, `mermaid`, `katex`, `DOMPurify`), live file-watching, a workspace tree & Table of Contents sidebar, `⌘K` Quick File Picker, `⌘⇧P` Command Palette, and the `markyd` command-line tool.

## In Action

| Dark Liquid Glass + TOC Sidebar | Light Liquid Glass + TOC Sidebar |
| :---: | :---: |
| ![Dark Liquid Glass](docs/screenshots/dark-liquid-glass.png) | ![Light Liquid Glass](docs/screenshots/light-liquid-glass.png) |

| Standalone Mermaid Stage | `⌘K` Quick File Picker |
| :---: | :---: |
| ![Mermaid Stage](docs/screenshots/mermaid-stage.png) | ![Quick File Picker](docs/screenshots/quick-file-picker.png) |

<p align="center">
  <img src="docs/screenshots/command-palette.png" alt="Command Palette" width="85%" />
  <br />
  <em>⌘⇧P Command Palette</em>
</p>

## Features

- **100% Offline Rendering**: All JavaScript, CSS, and KaTeX WOFF2 fonts are bundled locally inside `Resources/WebBundle` and served through custom `markyd-app://` and `markyd-local://` URL scheme handlers with a strict Content Security Policy (`connect-src 'none'`).
- **Remote Image Privacy Guard**: Linked `https://` images render out of the box by default, with a one-click **Allow Remote Images** toggle in Settings (`⌘,`) to block external requests and show a privacy placeholder for strict offline mode.
- **Print & Export (`⌘P`, `⇧⌘E`)**: Native print sheet and export to PDF, self-contained Standalone HTML, and Mermaid SVG.
- **Presentation / Slides Mode (`⌥⌘P`)**: Renders `---`-delimited Markdown slide decks in a distraction-free Liquid Glass stage with speaker notes (`<!-- Note: ... -->` / `???`).
- **Highlights & Notes**: Select text to highlight and attach persistent per-file notes synced to source line numbers.
- **Navigation History, Fragment Anchors & Transclusions**: Back/Forward tab history (`⌘[` / `⌘]`), `#heading` section jumps, Obsidian `![[embed]]` and MultiMarkdown `{{file.md}}` transclusions.
- **Workspace Search (`⇧⌘F`) & Raw Source (`⌥⌘U`)**: Full-text search across workspace folders, line-numbered raw source inspector, and one-click **Open in External Editor** (`⌥⌘E`).
- **CSV / TSV Preview & Quick Look**: Sortable offline table cards for `.csv`/`.tsv` files and fenced ```` ```csv ````/```` ```tsv ```` blocks, plus a Finder Quick Look preview extension (`MarkydQuickLook.appex`).
- **Typography, Custom CSS & Session Restore**: Configurable body/code fonts, reading width, line height, sanitized local custom CSS, and automatic tab/scroll restoration.
- **6 Liquid Glass Themes**: Calibrated light and dark palettes with adjustable glass translucency (`subtle`, `balanced`, `vivid`):
  - `liquid-glass` — Liquid Glass (default macOS Tahoe translucency)
  - `frosted-paper` — Frosted Paper (crisp editorial reading)
  - `obsidian-frost` — Obsidian Frost (deep smoked contrast)
  - `nord-glass` — Nord Glass (cool Arctic palette)
  - `solarized-mist` — Solarized Mist (low-glare balanced tones)
  - `tokyo-crystal` — Tokyo Crystal (vibrant syntax-focused palette)
- **Smart `.mmd` Disambiguation**: Inspects `.mmd` files (stripping leading whitespace, `%%` comments, and `--- ... ---` YAML frontmatter) to distinguish standalone Mermaid diagrams from MultiMarkdown prose, with a live toolbar override toggle.
- **Interactive Mermaid Diagrams**: Standalone `.mmd` stage and fenced ```` ```mermaid ```` blocks with pan/wheel zoom, fit/reset, SVG copy, and fullscreen modal.
- **Syntax Highlighting & Auto-Detection**: Explicit language hints plus automatic detection across ~48 languages for hint-less fenced code blocks, with copy-to-clipboard buttons.
- **Live Reload**: `DispatchSource`-backed file watcher with 80ms debounce and atomic rename-replace handling (e.g. Vim, Neovim, VS Code, Xcode saves).

## Architecture

| Component | Target / Path | Role |
| :--- | :--- | :--- |
| **Core Framework** | `MarkydCore` (`Sources/MarkydCore`) | Document detection (`DocumentKind`), theme presets, `FileWatcher`, `WorkspaceNode` directory scanner, `LocalAssetSchemeHandler` (`markyd-app://`, `markyd-local://`), `CLIProtocol`, `CLIInstaller`, and extension protocols. |
| **CLI Tool** | `markyd` (`Sources/MarkydCLI`) | Embedded at `Markyd.app/Contents/MacOS/markyd-cli` (symlinked as `markyd`); handles file/folder/stdin input and dispatches IPC requests via `markyd://open?req=<uuid>`. |
| **macOS App** | `Markyd` (`Sources/MarkydApp`) | SwiftUI + AppKit Liquid Glass shell, native tabbed windowing, shared `WKProcessPool`, TOC & Directory sidebars, Find bar, Theme popover, and Settings. |
| **Offline Web Bundle** | `WebRenderer/` -> `Resources/WebBundle/` | `esbuild` bundle of `markdown-it`, `highlight.js`, `mermaid`, `katex`, and `DOMPurify` with `window.MarkydBridge`. |

## Install

1. Download the latest notarized `Markyd.dmg` from [GitHub Releases](https://github.com/mwirges/markyd/releases), open it, and drag **Markyd.app** into `/Applications`.
2. Install the `markyd` CLI from **Markyd → Install Command Line Tool…** (or symlink manually):
   ```bash
   mkdir -p ~/.local/bin
   ln -sf /Applications/Markyd.app/Contents/MacOS/markyd-cli ~/.local/bin/markyd
   ```

## CLI Usage

Install the CLI symlink into `~/.local/bin/markyd` from **Markyd → Install Command Line Tool...** or via `make install-cli` (or `markyd --install`).

```bash
# Open one or more Markdown / Mermaid files
markyd README.md Samples/showcase.md

# Open a folder in the workspace sidebar
markyd ./docs

# Pipe Markdown or Mermaid from stdin
cat Samples/architecture.mmd | markyd
echo "# Hello Glass" | markyd -

# Override theme, rendering mode, or windowing
markyd --theme tokyo-crystal --mode markdown README.md
markyd --new-window --wait Samples/showcase.md
```

### CLI Options

| Flag | Description |
| :--- | :--- |
| `--theme <id>` | Apply a theme preset (`liquid-glass`, `frosted-paper`, `obsidian-frost`, `nord-glass`, `solarized-mist`, `tokyo-crystal`) |
| `--mode <kind>` | Override document mode (`markdown`, `mermaid`, `multimarkdown`, `tabular`) |
| `-n`, `--new-window` | Open in a new Markyd window |
| `-w`, `--wait` | Wait until the opened tab or window closes |
| `--install [dest]` | Install `markyd` symlink (default `~/.local/bin/markyd`) |
| `--version` | Print version information |
| `-h`, `--help` | Show CLI usage help |

## Keyboard Shortcuts

### App & Window Commands

| Shortcut | Action |
| :--- | :--- |
| `⌘K` | Quick Open File… (directory browser & fuzzy search) |
| `⌘⇧P` | Command Palette… |
| `⌘O` | Open File |
| `⇧⌘O` | Open Folder |
| `⌘R` | Reload Document |
| `⌘W` | Close Tab |
| `⇧⌘[` / `⇧⌘]` | Previous Tab / Next Tab |
| `⌥⌘S` | Toggle Sidebar |
| `⇧⌘T` | Toggle Outline / Files Mode |
| `⌘F` | Find in Document |
| `⇧⌘F` | Search in Workspace |
| `⌘G` / `⇧⌘G` | Find Next / Find Previous |
| `⌘[` / `⌘]` | Navigate Back / Forward |
| `⌘P` / `⇧⌘E` | Print / Export as PDF |
| `⌥⌘P` | Toggle Presentation / Slides Mode |
| `⌥⌘U` / `⌥⌘E` | Toggle Raw Source / Open in External Editor |
| `⌥⌘C` / `⇧⌘C` | Copy Rendered Rich Text / Copy Markdown Source |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Reset Zoom |

### Document Navigation

| Shortcut | Action |
| :--- | :--- |
| `j` / `k` or `↓` / `↑` | Smooth scroll down / up (or pan in standalone Mermaid stage) |
| `h` / `l` or `←` / `→` | Scroll left / right (or pan in standalone Mermaid stage) |
| `d` / `u` or `Ctrl+D` / `Ctrl+U` | Half-page scroll down / up |
| `Space` / `PageDown` | Full-page scroll down |
| `Shift+Space` / `PageUp` | Full-page scroll up |
| `gg` / `Home` | Scroll to top |
| `G` / `End` | Scroll to bottom |
| `[` / `]` | Jump to previous / next heading |
| `/` | Open Find bar |
| `n` / `N` | Cycle to next / previous find match |
| `+` (`=`) / `-` / `0` | Zoom in / zoom out / reset in standalone Mermaid stage |

### Quick File Picker (`⌘K`) & Command Palette (`⌘⇧P`)

| Shortcut | Action |
| :--- | :--- |
| `↑` / `↓` or `Ctrl+N` / `Ctrl+P` | Move selection up / down |
| `Return` | Enter selected folder, open file in current tab, or execute command |
| `⌘Return` | Open selected file in a new tab (Quick File Picker) |
| `→` | Enter selected folder (Quick File Picker) |
| `Backspace` | Navigate up to parent directory when search query is empty |
| `Esc` | Close overlay |

## Building & Testing

Requirements: macOS 26.0+ (arm64), Xcode (Swift 6.0), [XcodeGen](https://github.com/yonaskolb/XcodeGen), and Node.js / npm (to rebuild `WebRenderer`).

```bash
# Build offline web bundle into Resources/WebBundle
make web-bundle

# Generate Markyd.xcodeproj from project.yml
make generate

# Build Markyd.app and embedded markyd CLI (Debug)
make build

# Run headless MarkydCore unit tests
make test

# Run UI smoke tests
make test-ui

# Install markyd CLI symlink to ~/.local/bin/markyd
make install-cli
```

Sample files are included in `Samples/` (`showcase.md`, `architecture.mmd`, `multimarkdown.mmd`).

## Signing, Packaging & Notarization

Release builds use Manual Developer ID signing, Hardened Runtime (`--options runtime --timestamp`), and inside-out signing (`MarkydCore.framework` -> `Contents/MacOS/markyd-cli` -> `Markyd.app`).

```bash
# Build Hardened Runtime Developer ID Release archive
make archive

# Build signed compressed UDZO DMG (.build/release/Markyd.dmg)
make dmg

# Local ad-hoc archive test (without Developer ID certificate)
./Scripts/archive-release.sh --adhoc --dmg

# Validate notarization readiness without contacting Apple
./Scripts/notarize.sh --dry-run

# Submit to Apple notarytool and staple ticket (uses keychain profile 'markyd-notary' or .asc.env)
MARKYD_NOTARY_SUBMIT=1 make notarize
```

## License & Acknowledgments

Markyd is released under the [MIT License](LICENSE).

Offline rendering is powered by:
- [markdown-it](https://github.com/markdown-it/markdown-it)
- [highlight.js](https://highlightjs.org/)
- [Mermaid](https://mermaid.js.org/)
- [KaTeX](https://katex.org/)
- [DOMPurify](https://github.com/cure53/DOMPurify)

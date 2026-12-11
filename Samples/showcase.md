---
title: Markyd Showcase
author: Markyd Team
date: 2026-12-11
tags: [markdown, mermaid, katex, liquid-glass]
status: ready
---

# Markyd Showcase

Welcome to **Markyd**, a native macOS 26 Liquid Glass viewer for Markdown, MultiMarkdown, and Mermaid diagrams. Everything in this showcase renders 100% offline inside a translucent `WKWebView` canvas.[^1]

## Typography & Callouts

Markyd supports GitHub & Obsidian-style callouts alongside standard Markdown prose, tables, task lists, and footnotes.

> [!NOTE]
> Local relative images and embedded Mermaid diagrams render completely offline via `markyd-app://` and `markyd-local://` custom scheme handlers.

> [!TIP]
> Press `⌥⌘S` to toggle the Table of Contents / Directory sidebar, or `⌘F` to search across rendered headings and code blocks.

> [!WARNING]
> Remote `https://` images are blocked by default until you enable **Allow Remote Images** in Settings (`⌘,`).

## Tables & Task Lists

### Glass Theme Matrix

| Theme ID | Display Name | Accent | Best For |
| :--- | :--- | :--- | :--- |
| `liquid-glass` | Liquid Glass | `#38BDF8` | Native macOS Tahoe translucency |
| `frosted-paper` | Frosted Paper | `#2563EB` | Long-form reading & docs |
| `obsidian-frost` | Obsidian Frost | `#818CF8` | Deep dark focus sessions |
| `nord-glass` | Nord Glass | `#88C0D0` | Cool Arctic contrast |
| `solarized-mist` | Solarized Mist | `#268BD2` | Balanced low-glare typography |
| `tokyo-crystal` | Tokyo Crystal | `#7AA2F7` | Vibrant syntax-heavy specs |

### Verification Checklist

- [x] YAML frontmatter parsed into a collapsible glass metadata card
- [x] GitHub-compatible heading IDs with live scroll-spy
- [x] Automatic language detection on hint-less fenced code blocks
- [ ] Try toggling Light / Dark appearance or Glass Translucency

## Mathematics (KaTeX)

Inline physics and information theory formulas render crisp vector math: $E = mc^2$ and $H(X) = -\sum_{i=1}^{n} p(x_i)\log_2 p(x_i)$.

Block equations support full LaTeX alignment and operators:

$$
\nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}, \qquad \mathcal{F}\{f(t)\}(\omega) = \int_{-\infty}^{\infty} f(t)\,e^{-i\omega t}\,dt
$$

## Syntax Highlighting

### Explicit Language Hints

```swift
import MarkydCore

let kind = DocumentKind.detect(url: fileURL, content: source)
let options = RenderOptions(
    themeId: "liquid-glass",
    appearance: .system,
    glassIntensity: .balanced
)
```

```python
from pathlib import Path

def count_headings(path: Path) -> int:
    return sum(1 for line in path.read_text().splitlines() if line.startswith("#"))
```

```rust
pub fn clamp_opacity(value: f64) -> f64 {
    value.clamp(0.25, 1.0)
}
```

```bash
# Open a directory or pipe stdin directly into Markyd
cat Samples/showcase.md | markyd --theme tokyo-crystal
```

### Auto-Detected Fenced Blocks (No Language Hint)

```
interface RenderPayload {
  docToken: string;
  kind: "markdown" | "mermaid" | "multiMarkdown";
  themeId: string;
  glassOpacity: number;
  enableMath: boolean;
}
```

```
SELECT theme_id, COUNT(*) AS opens
FROM recent_documents
WHERE allow_remote_images = FALSE
GROUP BY theme_id
ORDER BY opens DESC;
```

## Embedded Mermaid Diagram

```mermaid
flowchart LR
    CLI["markyd CLI / Finder"] -->|markyd://open| App["Markyd.app"]
    App -->|Detect Kind| Core["MarkydCore"]
    Core -->|Watch File| FS["DispatchSource"]
    Core -->|Render Payload| Web["WKWebView (Offline WebBundle)"]
    Web -->|TOC & Links| App
```

## Local & Remote Images

### Local Relative SVG & PNG Assets

![Markyd Offline Pipeline](./assets/sample-diagram.svg)

![Markyd Frosted Glass Preview](./assets/sample-preview.png)

### Remote Image Privacy Guard

When **Allow Remote Images** is off, this `https://` image renders a privacy placeholder instead of making a network request:

![GitHub Markdown Topic Icon](https://raw.githubusercontent.com/github/explore/main/topics/markdown/markdown.png)

[^1]: Bundled offline assets include `markdown-it`, `highlight.js`, `mermaid`, `katex`, and `DOMPurify`.

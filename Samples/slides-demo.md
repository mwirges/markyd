---
title: Markyd Presentation Demo
---

# Markyd Liquid Glass

Native macOS 26 viewer for **Markdown**, **MultiMarkdown**, **Mermaid**, and **CSV / TSV**.

- Built on SwiftUI + AppKit Liquid Glass
- 100% offline `WKWebView` rendering pipeline
- Live reload with scroll anchor preservation

<!-- Note: Welcome to the Markyd Presentation Demo. Press Space, Right Arrow, or 'j' to advance slides, and 'n' to toggle speaker notes. -->

---

## Developer Workflow

```swift
let options = RenderOptions(
    themeId: "liquid-glass",
    bodyFont: .systemSans,
    contentWidth: .standard
)
```

???
Highlight that Markyd stays fast and completely offline—no external fonts or telemetry required.
Also mention raw source inspection (⌥⌘U) and external editor handoff (⌥⌘E).

---

## Architecture Overview

```mermaid
flowchart LR
    CLI[markyd CLI] --> Core[MarkydCore]
    Core --> App[Markyd.app]
    Core --> QL[MarkydQuickLook.appex]
    App --> Web[Offline WebBundle]
```

---

## Export & Share

1. Print natively with `⌘P`
2. Export to PDF with `⇧⌘E`
3. Export standalone HTML or Mermaid SVGs
4. Copy formatted rich text (`⌥⌘C`) or Markdown (`⇧⌘C`)

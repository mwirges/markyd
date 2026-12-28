import AppKit
import MarkydCore
import SwiftUI

/// Top-anchored Liquid Glass `⌘⇧P` Command Palette for fuzzy-searching and invoking
/// all Markyd actions, navigation, themes, and rendering toggles.
@MainActor
public struct CommandPaletteOverlay: View {
    public let appState: AppState
    public let session: WindowSessionState
    public let onDismiss: () -> Void

    @Environment(\.openSettings) private var openSettings

    private struct PaletteCommand: Identifiable {
        let id: String
        let category: String
        let title: String
        let keywords: String
        let symbol: String
        let shortcut: String?
        let isEnabled: Bool
        let isActive: Bool
        let action: @MainActor () -> Void
    }

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var keyMonitor: Any?
    @FocusState private var isSearchFocused: Bool

    public init(
        appState: AppState,
        session: WindowSessionState,
        onDismiss: @escaping () -> Void
    ) {
        self.appState = appState
        self.session = session
        self.onDismiss = onDismiss
    }

    private var allCommands: [PaletteCommand] {
        let hasActiveTab = session.activeTab != nil
        let hasMultipleTabs = session.tabs.count > 1
        let canToggleMMD: Bool = {
            guard let doc = session.activeTab?.document else { return false }
            switch doc.source {
            case .stdinBuffer:
                return true
            case .file(let url):
                return url.pathExtension.lowercased() == "mmd"
            }
        }()

        var cmds: [PaletteCommand] = [
            // File & Window
            PaletteCommand(
                id: "file.quickOpen",
                category: "File",
                title: "Quick Open File…",
                keywords: "quick file picker browse directory",
                symbol: "magnifyingglass.circle",
                shortcut: "⌘K",
                isEnabled: true,
                isActive: false
            ) {
                session.showQuickFilePicker()
            },
            PaletteCommand(
                id: "file.open",
                category: "File",
                title: "Open File…",
                keywords: "open document markdown mermaid",
                symbol: "doc",
                shortcut: "⌘O",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.presentOpenFilePanel(in: session)
            },
            PaletteCommand(
                id: "file.openFolder",
                category: "File",
                title: "Open Folder…",
                keywords: "workspace directory tree",
                symbol: "folder",
                shortcut: "⇧⌘O",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.presentOpenFolderPanel(in: session)
            },
            PaletteCommand(
                id: "window.new",
                category: "Window",
                title: "New Window",
                keywords: "create window",
                symbol: "macwindow.badge.plus",
                shortcut: "⌘N",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.openManagedWindow()
            },
            PaletteCommand(
                id: "file.reload",
                category: "File",
                title: "Reload Document",
                keywords: "refresh reload disk",
                symbol: "arrow.clockwise",
                shortcut: "⌘R",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.reloadActiveTab(preserveScroll: true)
            },
            PaletteCommand(
                id: "file.closeTab",
                category: "Window",
                title: "Close Tab",
                keywords: "close tab window",
                symbol: "xmark.square",
                shortcut: "⌘W",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                session.closeActiveTabOrWindow()
            },
            PaletteCommand(
                id: "file.reveal",
                category: "File",
                title: "Reveal in Finder",
                keywords: "finder show path",
                symbol: "finder",
                shortcut: nil,
                isEnabled: session.activeTab?.document.source.revealableFileURL != nil || !session.workspaceRoots.isEmpty,
                isActive: false
            ) {
                onDismiss()
                session.revealActiveDocumentInFinder()
            },
            PaletteCommand(
                id: "file.externalEditor",
                category: "File",
                title: "Open in External Editor",
                keywords: "edit cursor zed vscode vim textedit",
                symbol: "square.and.pencil",
                shortcut: "⌥⌘E",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.openActiveDocumentInExternalEditor()
            },
            PaletteCommand(
                id: "edit.copyRichText",
                category: "Edit",
                title: "Copy Rendered Rich Text",
                keywords: "copy rtf html formatted clipboard",
                symbol: "doc.on.clipboard",
                shortcut: "⌥⌘C",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.copyRenderedRichText()
            },
            PaletteCommand(
                id: "edit.copyMarkdown",
                category: "Edit",
                title: "Copy Markdown Source",
                keywords: "copy raw markdown text clipboard",
                symbol: "doc.on.doc",
                shortcut: "⇧⌘C",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.copyMarkdownSource()
            },
            PaletteCommand(
                id: "file.print",
                category: "File",
                title: "Print Document…",
                keywords: "print paper dialog",
                symbol: "printer",
                shortcut: "⌘P",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.printActiveDocument()
            },
            PaletteCommand(
                id: "file.exportPDF",
                category: "Export",
                title: "Export as PDF…",
                keywords: "save pdf document",
                symbol: "doc.richtext",
                shortcut: "⇧⌘E",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.exportActiveDocument(format: .pdf)
            },
            PaletteCommand(
                id: "file.exportHTML",
                category: "Export",
                title: "Export as Standalone HTML…",
                keywords: "save html self-contained web",
                symbol: "chevron.left.forwardslash.chevron.right",
                shortcut: nil,
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.exportActiveDocument(format: .standaloneHTML)
            },
            PaletteCommand(
                id: "file.exportMermaidSVG",
                category: "Export",
                title: "Export Mermaid SVG…",
                keywords: "diagram vector svg save",
                symbol: "point.3.connected.trianglepath.dotted",
                shortcut: nil,
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.exportActiveDocument(format: .mermaidSVG)
            },

            // Tabs & Navigation
            PaletteCommand(
                id: "tab.next",
                category: "Navigation",
                title: "Next Tab",
                keywords: "switch tab forward",
                symbol: "arrow.right.square",
                shortcut: "⇧⌘]",
                isEnabled: hasMultipleTabs,
                isActive: false
            ) {
                onDismiss()
                session.selectNextTab()
            },
            PaletteCommand(
                id: "tab.prev",
                category: "Navigation",
                title: "Previous Tab",
                keywords: "switch tab backward",
                symbol: "arrow.left.square",
                shortcut: "⇧⌘[",
                isEnabled: hasMultipleTabs,
                isActive: false
            ) {
                onDismiss()
                session.selectPreviousTab()
            },
            PaletteCommand(
                id: "nav.back",
                category: "Navigation",
                title: "Navigate Back",
                keywords: "history back previous link",
                symbol: "chevron.left",
                shortcut: "⌘[",
                isEnabled: session.canNavigateBack,
                isActive: false
            ) {
                onDismiss()
                session.navigateBack()
            },
            PaletteCommand(
                id: "nav.forward",
                category: "Navigation",
                title: "Navigate Forward",
                keywords: "history forward next link",
                symbol: "chevron.right",
                shortcut: "⌘]",
                isEnabled: session.canNavigateForward,
                isActive: false
            ) {
                onDismiss()
                session.navigateForward()
            },
            PaletteCommand(
                id: "nav.top",
                category: "Navigation",
                title: "Scroll to Top",
                keywords: "top beginning document",
                symbol: "arrow.up.to.line",
                shortcut: "gg",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.scrollToTop()
            },
            PaletteCommand(
                id: "nav.bottom",
                category: "Navigation",
                title: "Scroll to Bottom",
                keywords: "bottom end document",
                symbol: "arrow.down.to.line",
                shortcut: "G",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.scrollToBottom()
            },
            PaletteCommand(
                id: "nav.nextHeading",
                category: "Navigation",
                title: "Next Heading",
                keywords: "section toc jump forward",
                symbol: "chevron.down.circle",
                shortcut: "]",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.jumpToNextHeading()
            },
            PaletteCommand(
                id: "nav.prevHeading",
                category: "Navigation",
                title: "Previous Heading",
                keywords: "section toc jump backward",
                symbol: "chevron.up.circle",
                shortcut: "[",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                onDismiss()
                session.jumpToPreviousHeading()
            },

            // View & Search
            PaletteCommand(
                id: "view.sidebar",
                category: "View",
                title: "Toggle Sidebar",
                keywords: "hide show left pane",
                symbol: "sidebar.left",
                shortcut: "⌥⌘S",
                isEnabled: true,
                isActive: session.isSidebarVisible
            ) {
                onDismiss()
                session.toggleSidebar()
            },
            PaletteCommand(
                id: "view.outline",
                category: "View",
                title: "Show Outline Sidebar",
                keywords: "toc headings outline",
                symbol: "list.bullet.indent",
                shortcut: "⇧⌘T",
                isEnabled: true,
                isActive: session.isSidebarVisible && session.sidebarMode == .outline
            ) {
                onDismiss()
                session.sidebarMode = .outline
                session.isSidebarVisible = true
            },
            PaletteCommand(
                id: "view.files",
                category: "View",
                title: "Show Files Sidebar",
                keywords: "directory folder tree",
                symbol: "folder",
                shortcut: nil,
                isEnabled: true,
                isActive: session.isSidebarVisible && session.sidebarMode == .files
            ) {
                onDismiss()
                session.sidebarMode = .files
                session.isSidebarVisible = true
            },
            PaletteCommand(
                id: "view.find",
                category: "View",
                title: "Find in Document…",
                keywords: "search text highlight",
                symbol: "magnifyingglass",
                shortcut: "⌘F",
                isEnabled: hasActiveTab,
                isActive: false
            ) {
                session.showFindBar()
            },
            PaletteCommand(
                id: "view.workspaceSearch",
                category: "View",
                title: "Search in Workspace…",
                keywords: "grep full text search folder files",
                symbol: "text.magnifyingglass",
                shortcut: "⇧⌘F",
                isEnabled: true,
                isActive: false
            ) {
                session.showWorkspaceSearch()
            },
            PaletteCommand(
                id: "view.rawSource",
                category: "View",
                title: "Toggle Raw Source",
                keywords: "plain text markdown source line numbers",
                symbol: "chevron.left.forwardslash.chevron.right",
                shortcut: "⌥⌘U",
                isEnabled: hasActiveTab,
                isActive: session.activeTab?.isShowingRawSource == true
            ) {
                onDismiss()
                session.toggleRawSourceForActiveTab()
            },
            PaletteCommand(
                id: "view.presentation",
                category: "View",
                title: "Toggle Presentation / Slides Mode",
                keywords: "slides deck keynote present",
                symbol: "play.rectangle",
                shortcut: "⌥⌘P",
                isEnabled: hasActiveTab,
                isActive: session.isPresentationMode
            ) {
                onDismiss()
                session.togglePresentationMode()
            },
            PaletteCommand(
                id: "view.annotations",
                category: "View",
                title: "Show Highlights & Notes Sidebar",
                keywords: "annotations highlights notes",
                symbol: "highlighter",
                shortcut: nil,
                isEnabled: hasActiveTab,
                isActive: session.isSidebarVisible && session.sidebarMode == .annotations
            ) {
                onDismiss()
                session.sidebarMode = .annotations
                session.isSidebarVisible = true
            },
            PaletteCommand(
                id: "view.zoomIn",
                category: "View",
                title: "Zoom In",
                keywords: "text size font larger",
                symbol: "plus.magnifyingglass",
                shortcut: "⌘+",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.zoomIn()
            },
            PaletteCommand(
                id: "view.zoomOut",
                category: "View",
                title: "Zoom Out",
                keywords: "text size font smaller",
                symbol: "minus.magnifyingglass",
                shortcut: "⌘-",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.zoomOut()
            },
            PaletteCommand(
                id: "view.zoomReset",
                category: "View",
                title: "Actual Size",
                keywords: "reset zoom 100%",
                symbol: "1.magnifyingglass",
                shortcut: "⌘0",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.resetZoom()
            },
            PaletteCommand(
                id: "view.switchMode",
                category: "View",
                title: "Switch .mmd Mode (Mermaid ↔ Markdown)",
                keywords: "mmd multimarkdown mermaid diagram",
                symbol: "arrow.triangle.2.circlepath",
                shortcut: nil,
                isEnabled: canToggleMMD,
                isActive: false
            ) {
                onDismiss()
                session.toggleMermaidModeForActiveTab()
            }
        ]

        // Themes
        for preset in ThemePreset.all {
            cmds.append(
                PaletteCommand(
                    id: "theme.\(preset.id)",
                    category: "Theme",
                    title: "Theme: \(preset.name)",
                    keywords: preset.subtitle,
                    symbol: "paintpalette",
                    shortcut: nil,
                    isEnabled: true,
                    isActive: appState.renderOptions.themeId == preset.id
                ) {
                    onDismiss()
                    appState.updateRenderOptions { $0.themeId = preset.id }
                }
            )
        }

        // Appearances
        for mode in AppearanceMode.allCases {
            cmds.append(
                PaletteCommand(
                    id: "appearance.\(mode.rawValue)",
                    category: "Appearance",
                    title: "Appearance: \(mode.displayName)",
                    keywords: "light dark system color scheme",
                    symbol: mode == .dark ? "moon.fill" : (mode == .light ? "sun.max.fill" : "circle.lefthalf.filled"),
                    shortcut: nil,
                    isEnabled: true,
                    isActive: appState.renderOptions.appearance == mode
                ) {
                    onDismiss()
                    appState.updateRenderOptions { $0.appearance = mode }
                }
            )
        }

        // Glass Intensity
        for intensity in GlassIntensity.allCases {
            cmds.append(
                PaletteCommand(
                    id: "glass.\(intensity.rawValue)",
                    category: "Glass",
                    title: "Glass Translucency: \(intensity.displayName)",
                    keywords: "opacity blur frosted translucency",
                    symbol: "drop.halffull",
                    shortcut: nil,
                    isEnabled: true,
                    isActive: appState.renderOptions.glassIntensity == intensity
                ) {
                    onDismiss()
                    appState.updateRenderOptions { $0.glassIntensity = intensity }
                }
            )
        }

        // Rendering & App Toggles
        cmds.append(contentsOf: [
            PaletteCommand(
                id: "toggle.liveReload",
                category: "Rendering",
                title: "Toggle Live Auto-Reload",
                keywords: "watch file changes",
                symbol: "arrow.triangle.2.circlepath.doc.on.clipboard",
                shortcut: nil,
                isEnabled: true,
                isActive: appState.renderOptions.liveReloadEnabled
            ) {
                onDismiss()
                appState.updateRenderOptions { $0.liveReloadEnabled.toggle() }
            },
            PaletteCommand(
                id: "toggle.remoteImages",
                category: "Rendering",
                title: "Toggle Remote HTTPS Images",
                keywords: "privacy network images",
                symbol: "photo",
                shortcut: nil,
                isEnabled: true,
                isActive: appState.renderOptions.allowRemoteImages
            ) {
                onDismiss()
                appState.updateRenderOptions { $0.allowRemoteImages.toggle() }
            },
            PaletteCommand(
                id: "toggle.math",
                category: "Rendering",
                title: "Toggle KaTeX Math",
                keywords: "latex formulas equations",
                symbol: "function",
                shortcut: nil,
                isEnabled: true,
                isActive: appState.renderOptions.enableMath
            ) {
                onDismiss()
                appState.updateRenderOptions { $0.enableMath.toggle() }
            },
            PaletteCommand(
                id: "toggle.callouts",
                category: "Rendering",
                title: "Toggle GitHub & Obsidian Callouts",
                keywords: "admonitions note tip warning",
                symbol: "exclamationmark.bubble",
                shortcut: nil,
                isEnabled: true,
                isActive: appState.renderOptions.enableCallouts
            ) {
                onDismiss()
                appState.updateRenderOptions { $0.enableCallouts.toggle() }
            },
            PaletteCommand(
                id: "toggle.frontmatter",
                category: "Rendering",
                title: "Toggle Frontmatter Card",
                keywords: "yaml metadata card",
                symbol: "list.bullet.rectangle",
                shortcut: nil,
                isEnabled: true,
                isActive: appState.renderOptions.enableFrontmatterCard
            ) {
                onDismiss()
                appState.updateRenderOptions { $0.enableFrontmatterCard.toggle() }
            },
            PaletteCommand(
                id: "app.settings",
                category: "App",
                title: "Open Settings…",
                keywords: "preferences options",
                symbol: "gearshape",
                shortcut: "⌘,",
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                openSettings()
            },
            PaletteCommand(
                id: "app.installCLI",
                category: "App",
                title: "Install Command Line Tool…",
                keywords: "terminal cli symlink markyd",
                symbol: "terminal",
                shortcut: nil,
                isEnabled: true,
                isActive: false
            ) {
                onDismiss()
                appState.installCLITool()
            }
        ])

        return cmds
    }

    private var filteredCommands: [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allCommands }

        return allCommands
            .compactMap { cmd -> (cmd: PaletteCommand, score: Int)? in
                guard let score = fuzzyScore(query: trimmed, command: cmd) else { return nil }
                return (cmd, score)
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.cmd.title < rhs.cmd.title
            }
            .map(\.cmd)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.20)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                promptBar
                Divider().opacity(0.6)
                commandList
                footerHints
            }
            .frame(width: 600)
            .frame(maxHeight: 460)
            .liquidGlassSurface(cornerRadius: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            .padding(.top, 58)
        }
        .onAppear {
            selectedIndex = 0
            installKeyMonitor()
            isSearchFocused = true
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commandPaletteOverlay")
    }

    private var promptBar: some View {
        HStack(spacing: 10) {
            Text(">")
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.accentColor)

            TextField("Type a command…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .focused($isSearchFocused)
                .accessibilityIdentifier("commandPaletteSearchField")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var commandList: some View {
        let items = filteredCommands
        if items.isEmpty {
            VStack(spacing: 8) {
                Spacer(minLength: 24)
                Image(systemName: "command")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("No matching commands")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, minHeight: 150)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, cmd in
                            commandRow(cmd, isSelected: index == selectedIndex)
                                .id(cmd.id)
                                .onTapGesture {
                                    selectedIndex = index
                                    execute(cmd)
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    guard items.indices.contains(newIdx) else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(items[newIdx].id, anchor: .center)
                    }
                }
            }
        }
    }

    private func commandRow(_ cmd: PaletteCommand, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: cmd.symbol)
                .font(.system(size: 12.5))
                .foregroundStyle(cmd.isActive ? Color.accentColor : .secondary)
                .frame(width: 20)

            Text(cmd.category)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            Text(cmd.title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(cmd.isEnabled ? .primary : .tertiary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if cmd.isActive {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }

            if let shortcut = cmd.shortcut {
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.38) : Color.clear, lineWidth: 0.75)
        )
        .opacity(cmd.isEnabled ? 1.0 : 0.55)
        .contentShape(Rectangle())
    }

    private var footerHints: some View {
        HStack(spacing: 14) {
            hintBadge("↑↓", "Select")
            hintBadge("↩", "Run Command")
            Spacer()
            hintBadge("Esc", "Close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.035))
    }

    private func hintBadge(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Execution & Keyboard Monitor

    private func execute(_ command: PaletteCommand) {
        guard command.isEnabled else { return }
        command.action()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.keyWindow != nil else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            switch event.keyCode {
            case 53: // Esc
                onDismiss()
                return nil
            case 125: // Down
                moveSelection(delta: 1)
                return nil
            case 126: // Up
                moveSelection(delta: -1)
                return nil
            case 36, 76: // Return
                let items = filteredCommands
                if items.indices.contains(selectedIndex) {
                    execute(items[selectedIndex])
                }
                return nil
            default:
                if flags == .control && key == "n" {
                    moveSelection(delta: 1)
                    return nil
                }
                if flags == .control && key == "p" {
                    moveSelection(delta: -1)
                    return nil
                }
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func moveSelection(delta: Int) {
        let count = filteredCommands.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    // MARK: - Fuzzy Scoring

    private func fuzzyScore(query: String, command: PaletteCommand) -> Int? {
        let q = query.lowercased()
        let title = command.title.lowercased()
        let categoryTitle = "\(command.category.lowercased()) \(title)"
        let combined = "\(categoryTitle) \(command.keywords.lowercased())"

        if title.hasPrefix(q) { return 400 - title.count }
        if categoryTitle.contains(q) { return 300 - title.count }
        if combined.contains(q) { return 200 - title.count }

        // Fuzzy subsequence match across combined string
        var qIdx = q.startIndex
        var cIdx = combined.startIndex
        var gapPenalty = 0
        while qIdx < q.endIndex && cIdx < combined.endIndex {
            if q[qIdx] == combined[cIdx] {
                qIdx = q.index(after: qIdx)
            } else {
                gapPenalty += 1
            }
            cIdx = combined.index(after: cIdx)
        }
        guard qIdx == q.endIndex else { return nil }
        return max(10, 120 - gapPenalty)
    }
}

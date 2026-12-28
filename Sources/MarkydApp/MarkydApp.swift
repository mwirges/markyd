import MarkydCore
import SwiftUI

@main
public struct MarkydApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState.shared

    public init() {}

    public var body: some Scene {
        Settings {
            SettingsView(appState: appState)
        }
        .commands {
            MarkydCommands(appState: appState)
        }
    }
}

@MainActor
private struct MarkydCommands: Commands {
    @Bindable var appState: AppState
    @FocusedValue(\.windowSession) private var focusedSession

    private var targetSession: WindowSessionState? {
        focusedSession ?? appState.activeWindowSession
    }

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("Install Command Line Tool…") {
                appState.installCLITool()
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Window") {
                appState.openManagedWindow()
            }
            .keyboardShortcut("n", modifiers: .command)

            Divider()

            Button("Quick Open File…") {
                targetSession?.showQuickFilePicker()
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(targetSession == nil)

            Button("Open…") {
                appState.presentOpenFilePanel(in: targetSession)
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Open Folder…") {
                appState.presentOpenFolderPanel(in: targetSession)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Menu("Open Recent") {
                if appState.recentURLs.isEmpty {
                    Text("No Recent Items")
                } else {
                    ForEach(appState.recentURLs, id: \.self) { url in
                        Button(url.lastPathComponent) {
                            let session = targetSession ?? appState.openManagedWindow()
                            session.openURL(url, inNewTab: true)
                        }
                    }
                    Divider()
                    Button("Clear Menu") {
                        appState.clearRecentURLs()
                    }
                }
            }

            Divider()

            Button("Reload") {
                targetSession?.reloadActiveTab(preserveScroll: true)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(targetSession?.activeTab == nil)

            Button("Reveal in Finder") {
                targetSession?.revealActiveDocumentInFinder()
            }
            .disabled(
                targetSession?.activeTab?.document.source.revealableFileURL == nil
                    && (targetSession?.workspaceRoots.isEmpty ?? true)
            )

            Button("Open in External Editor") {
                targetSession?.openActiveDocumentInExternalEditor()
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(targetSession?.activeTab == nil)

            Divider()

            Menu("Export") {
                Button("Export as PDF…") {
                    targetSession?.exportActiveDocument(format: .pdf)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(targetSession?.activeTab == nil)

                Button("Export as Standalone HTML…") {
                    targetSession?.exportActiveDocument(format: .standaloneHTML)
                }
                .disabled(targetSession?.activeTab == nil)

                Button("Export Mermaid SVG…") {
                    targetSession?.exportActiveDocument(format: .mermaidSVG)
                }
                .disabled(targetSession?.activeTab == nil)
            }

            Button("Print…") {
                targetSession?.printActiveDocument()
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(targetSession?.activeTab == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                targetSession?.closeActiveTabOrWindow()
            }
            .keyboardShortcut("w", modifiers: .command)
        }

        CommandGroup(after: .textEditing) {
            Divider()

            Button("Copy Rendered Rich Text") {
                targetSession?.copyRenderedRichText()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(targetSession?.activeTab == nil)

            Button("Copy Markdown Source") {
                targetSession?.copyMarkdownSource()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(targetSession?.activeTab == nil)

            Divider()

            Button("Find…") {
                targetSession?.showFindBar()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(targetSession?.activeTab == nil)

            Button("Find Next") {
                targetSession?.findNext()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(targetSession?.activeTab == nil)

            Button("Find Previous") {
                targetSession?.findPrevious()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(targetSession?.activeTab == nil)

            Button("Search in Workspace…") {
                targetSession?.showWorkspaceSearch()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(targetSession == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Command Palette…") {
                targetSession?.showCommandPalette()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(targetSession == nil)

            Divider()

            Button("Toggle Sidebar") {
                targetSession?.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("Toggle Outline") {
                targetSession?.toggleOutline()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("Toggle Raw Source") {
                targetSession?.toggleRawSourceForActiveTab()
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            .disabled(targetSession?.activeTab == nil)

            Button("Presentation Mode") {
                targetSession?.togglePresentationMode()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(targetSession?.activeTab == nil)

            Button("Show Highlights & Notes") {
                targetSession?.sidebarMode = .annotations
                targetSession?.isSidebarVisible = true
            }
            .disabled(targetSession?.activeTab == nil)

            Divider()

            Button("Back") {
                targetSession?.navigateBack()
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!(targetSession?.canNavigateBack ?? false))

            Button("Forward") {
                targetSession?.navigateForward()
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!(targetSession?.canNavigateForward ?? false))

            Divider()

            Button("Next Heading") {
                targetSession?.jumpToNextHeading()
            }
            .disabled(targetSession?.activeTab == nil)

            Button("Previous Heading") {
                targetSession?.jumpToPreviousHeading()
            }
            .disabled(targetSession?.activeTab == nil)

            Button("Scroll to Top") {
                targetSession?.scrollToTop()
            }
            .disabled(targetSession?.activeTab == nil)

            Button("Scroll to Bottom") {
                targetSession?.scrollToBottom()
            }
            .disabled(targetSession?.activeTab == nil)

            Divider()

            Button("Next Tab") {
                targetSession?.selectNextTab()
            }
            .keyboardShortcut("]", modifiers: [.command, .shift])
            .disabled((targetSession?.tabs.count ?? 0) < 2)

            Button("Previous Tab") {
                targetSession?.selectPreviousTab()
            }
            .keyboardShortcut("[", modifiers: [.command, .shift])
            .disabled((targetSession?.tabs.count ?? 0) < 2)

            Divider()

            Button("Zoom In") {
                appState.zoomIn()
            }
            .keyboardShortcut("+", modifiers: .command)

            Button("Zoom Out") {
                appState.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Actual Size") {
                appState.resetZoom()
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button("Switch .mmd Mode (Mermaid ↔ Markdown)") {
                targetSession?.toggleMermaidModeForActiveTab()
            }
            .disabled(!canToggleModeForActiveTab)
        }

        CommandMenu("Theme") {
            ForEach(ThemePreset.all) { preset in
                Button {
                    appState.updateRenderOptions { $0.themeId = preset.id }
                } label: {
                    if appState.renderOptions.themeId == preset.id {
                        Label(preset.name, systemImage: "checkmark")
                    } else {
                        Text(preset.name)
                    }
                }
            }

            Divider()

            Menu("Appearance") {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Button {
                        appState.updateRenderOptions { $0.appearance = mode }
                    } label: {
                        if appState.renderOptions.appearance == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Menu("Glass Translucency") {
                ForEach(GlassIntensity.allCases, id: \.self) { intensity in
                    Button {
                        appState.updateRenderOptions { $0.glassIntensity = intensity }
                    } label: {
                        if appState.renderOptions.glassIntensity == intensity {
                            Label(intensity.displayName, systemImage: "checkmark")
                        } else {
                            Text(intensity.displayName)
                        }
                    }
                }
            }
        }
    }

    private var canToggleModeForActiveTab: Bool {
        guard let doc = targetSession?.activeTab?.document else { return false }
        switch doc.source {
        case .stdinBuffer:
            return true
        case .file(let url):
            return url.pathExtension.lowercased() == "mmd"
        }
    }
}

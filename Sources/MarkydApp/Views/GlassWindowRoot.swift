import AppKit
import MarkydCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Full-bleed macOS 26 Liquid Glass window shell hosting the collapsible sidebar,
/// multi-tab strip, floating Liquid Glass toolbar pills, WebRenderer viewport, and overlays.
@MainActor
public struct GlassWindowRoot: View {
    @Bindable public var appState: AppState
    @Bindable public var session: WindowSessionState

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var isDropTargeted = false
    @State private var isTabWindowDropTargeted = false
    @State private var stripDropInsertionIndex: Int?
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var keyMonitor: Any?
    @State private var lastGKeyTimestamp: TimeInterval = 0

    public init(appState: AppState, session: WindowSessionState) {
        self.appState = appState
        self.session = session
    }

    private var activeTheme: ThemePreset {
        ThemePreset.find(appState.renderOptions.themeId)
    }

    private var showModeOverridePill: Bool {
        guard let doc = session.activeTab?.document else { return false }
        switch doc.source {
        case .stdinBuffer:
            return true
        case .file(let url):
            return url.pathExtension.lowercased() == "mmd"
        }
    }

    public var body: some View {
        ZStack {
            WindowVisualEffectBackdrop()
                .ignoresSafeArea()

            themeTintBackdrop
                .ignoresSafeArea()

            GlassWindowConfigurator(
                appearance: appState.renderOptions.appearance,
                windowTitle: session.windowTitle
            ) { window in
                session.attachWindow(window)
            }
            .frame(width: 0, height: 0)

            if session.isPresentationMode,
               let deck = session.presentationDeck,
               let activeTab = session.activeTab {
                PresentationStageView(
                    deck: deck,
                    currentIndex: session.currentSlideIndex,
                    showSpeakerNotes: session.showSpeakerNotes,
                    sourceURL: activeTab.document.source.fileURL,
                    renderOptions: appState.renderOptions,
                    resolvedAppearance: appState.resolvedWebAppearance,
                    webEnvironment: appState.webEnvironment,
                    onNext: { session.nextSlide() },
                    onPrevious: { session.previousSlide() },
                    onGoToSlide: { session.goToSlide($0) },
                    onToggleNotes: { session.showSpeakerNotes.toggle() },
                    onExit: { session.exitPresentationMode() }
                )
                .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    if session.isSidebarVisible {
                        SidebarContainerView(
                            mode: $session.sidebarMode,
                            tocItems: session.activeTab?.tocItems ?? [],
                            activeHeadingID: session.activeTab?.activeHeadingID,
                            workspaceRoots: session.workspaceRoots,
                            activeFileURL: session.activeTab?.document.source.fileURL,
                            annotations: session.activeTab?.annotations ?? [],
                            selectedAnnotationID: session.activeTab?.selectedAnnotationID,
                            onSelectHeading: { headingID in
                                session.scrollToHeading(headingID)
                            },
                            onSelectFile: { url, newTab in
                                session.openFileURL(url, inNewTab: newTab)
                            },
                            onOpenFolder: {
                                appState.presentOpenFolderPanel(in: session)
                            },
                            onRefreshFolder: { url in
                                session.refreshFolderURL(url)
                            },
                            onRefreshAllFolders: {
                                session.refreshWorkspace()
                            },
                            onRemoveFolder: { url in
                                session.removeFolderURL(url)
                            },
                            onRevealInFinder: { url in
                                session.revealURLInFinder(url)
                            },
                            onSelectAnnotation: { anchor in
                                session.selectAnnotation(anchor)
                            },
                            onUpdateAnnotationNote: { id, note in
                                session.updateAnnotationNote(id: id, note: note)
                            },
                            onDeleteAnnotation: { id in
                                session.deleteAnnotation(id: id)
                            }
                        )
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    mainViewport
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .animation(.snappy(duration: 0.22), value: session.isSidebarVisible)

                if session.isQuickFilePickerVisible {
                    QuickFilePickerOverlay(
                        currentDirectoryURL: Binding(
                            get: { session.quickPickerDirectoryURL ?? session.defaultQuickPickerDirectoryURL },
                            set: { session.quickPickerDirectoryURL = $0 }
                        ),
                        onOpenFile: { url, newTab in
                            session.openURL(url, inNewTab: newTab)
                        },
                        onDismiss: {
                            session.dismissAllOverlays()
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if session.isCommandPaletteVisible {
                    CommandPaletteOverlay(
                        appState: appState,
                        session: session,
                        onDismiss: {
                            session.dismissAllOverlays()
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if session.isWorkspaceSearchVisible {
                    WorkspaceSearchOverlay(
                        rootURLs: session.workspaceRoots.isEmpty
                            ? [session.defaultQuickPickerDirectoryURL]
                            : session.workspaceRootURLs,
                        onSelectMatch: { match, newTab in
                            session.dismissAllOverlays()
                            session.openFileURL(
                                match.fileURL,
                                inNewTab: newTab,
                                initialScrollLine: match.lineNumber
                            )
                        },
                        onDismiss: {
                            session.dismissAllOverlays()
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                TabWindowDropOverlay(
                    sessionID: session.id,
                    onDropTargetChanged: { targeted in
                        isTabWindowDropTargeted = targeted
                    },
                    onDropTab: { payload in
                        appState.moveTab(
                            tabID: payload.tabID,
                            from: payload.sourceSessionID,
                            to: session.id,
                            at: nil
                        )
                    }
                )
                .ignoresSafeArea()

                if isTabWindowDropTargeted {
                    tabWindowDropHighlight
                        .transition(.opacity)
                }
            }
        }
        .animation(.snappy(duration: 0.16), value: session.isQuickFilePickerVisible)
        .animation(.snappy(duration: 0.16), value: session.isCommandPaletteVisible)
        .animation(.snappy(duration: 0.16), value: session.isWorkspaceSearchVisible)
        .animation(.snappy(duration: 0.18), value: session.isPresentationMode)
        .animation(.easeInOut(duration: 0.14), value: isTabWindowDropTargeted)
        .frame(minWidth: 760, minHeight: 540)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop(providers:))
        .onChange(of: controlActiveState) { _, newState in
            if newState == .key {
                appState.noteFocusedWindow(session)
            }
        }
        .onChange(of: TabDragCoordinator.shared.isDragging) { _, isDragging in
            if !isDragging {
                isTabWindowDropTargeted = false
                stripDropInsertionIndex = nil
            }
        }
        .onAppear {
            installWindowKeyMonitor()
        }
        .onDisappear {
            removeWindowKeyMonitor()
        }
    }

    private var themeTintBackdrop: some View {
        let opacity = appState.renderOptions.glassIntensity.cssOpacity
        let isDark = appState.resolvedWebAppearance == "dark"
        let baseHex = isDark ? activeTheme.previewDarkHex : activeTheme.previewLightHex
        return Color(hex: baseHex)
            .opacity(opacity * (isDark ? 0.36 : 0.28))
            .allowsHitTesting(false)
    }

    private var mainViewport: some View {
        ZStack(alignment: .top) {
            if let activeTab = session.activeTab {
                Group {
                    if activeTab.isShowingRawSource {
                        RawSourceView(
                            document: activeTab.document,
                            onOpenExternalEditor: {
                                session.openActiveDocumentInExternalEditor()
                            },
                            onCloseRawSource: {
                                activeTab.isShowingRawSource = false
                            },
                            onRevealInFinder: {
                                if let fileURL = activeTab.document.source.revealableFileURL {
                                    session.revealURLInFinder(fileURL)
                                }
                            }
                        )
                        .padding(.top, 8)
                    } else {
                        MarkdownWebView(controller: activeTab.webController)
                            .id(activeTab.id)
                    }
                }
                .padding(.top, session.tabs.count > 1 ? 84 : 52)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WelcomeGlassView(
                    recentURLs: appState.recentURLs,
                    cliStatus: appState.cliInstallStatus,
                    isDropTargeted: isDropTargeted,
                    onOpenFile: { appState.presentOpenFilePanel(in: session) },
                    onOpenFolder: { appState.presentOpenFolderPanel(in: session) },
                    onOpenRecent: { url in session.openURL(url, inNewTab: true) },
                    onClearRecents: { appState.clearRecentURLs() },
                    onInstallCLI: { appState.installCLITool() }
                )
            }

            VStack(spacing: 8) {
                floatingToolbarRow

                if session.tabs.count > 1 {
                    tabStripRow
                }

                if session.isFindBarVisible {
                    HStack {
                        Spacer()
                        FindBarOverlay(
                            query: $session.findQuery,
                            activeIndex: session.findActiveIndex,
                            totalCount: session.findTotalCount,
                            onQueryChange: { query in
                                session.updateFindQuery(query)
                            },
                            onFindNext: {
                                session.findNext()
                            },
                            onFindPrevious: {
                                session.findPrevious()
                            },
                            onClose: {
                                session.hideFindBar()
                            }
                        )
                    }
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer()

                if let errorMessage = session.errorMessage {
                    errorBanner(errorMessage)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.18), value: session.isFindBarVisible)
            .animation(.snappy(duration: 0.18), value: session.errorMessage)
        }
    }

    // MARK: - Floating Liquid Glass Toolbar

    private var floatingToolbarRow: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                leftToolbarPill

                Spacer(minLength: 8)

                if let activeTab = session.activeTab {
                    documentBreadcrumbPill(for: activeTab)
                }

                Spacer(minLength: 8)

                rightToolbarPill
            }
            .padding(.top, 10)
            .padding(.leading, session.isSidebarVisible ? 12 : 14)
            .padding(.trailing, 14)
        }
    }

    private var leftToolbarPill: some View {
        HStack(spacing: 4) {
            Button {
                session.toggleSidebar()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Toggle Sidebar (⌥⌘S)")
            .accessibilityIdentifier("toolbarSidebarButton")

            Divider()
                .frame(height: 14)

            Button {
                session.navigateBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!session.canNavigateBack)
            .help("Back (⌘[)")
            .accessibilityIdentifier("toolbarBackButton")

            Button {
                session.navigateForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!session.canNavigateForward)
            .help("Forward (⌘])")
            .accessibilityIdentifier("toolbarForwardButton")

            Divider()
                .frame(height: 14)

            Button {
                appState.presentOpenFilePanel(in: session)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open File… (⌘O)")
            .accessibilityIdentifier("toolbarOpenButton")

            Divider()
                .frame(height: 14)

            Button {
                session.showQuickFilePicker()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("⌘K")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Quick Open File… (⌘K)")
            .accessibilityIdentifier("toolbarQuickOpenButton")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .liquidGlassPill(interactive: true)
    }

    private func documentBreadcrumbPill(for tab: DocumentTabState) -> some View {
        let isSingleTab = session.tabs.count == 1
        let isBeingDragged = isSingleTab && TabDragCoordinator.shared.activeDrag?.tabID == tab.id

        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: symbolName(for: tab.document.effectiveKind))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                if let parentName = parentFolderLabel(for: tab.document.source) {
                    Text(parentName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("/")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                Text(tab.document.source.displayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if tab.showUpdatedPulse {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(.green)
                            .frame(width: 6, height: 6)
                        Text("Updated")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.14)))
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .overlay {
                if isSingleTab {
                    TabDragSourceOverlay(
                        sessionID: session.id,
                        tabID: tab.id,
                        title: tab.document.source.displayTitle,
                        symbolName: symbolName(for: tab.document.effectiveKind),
                        isSelected: true,
                        onClick: {
                            session.selectTab(tab.id)
                        },
                        onTearOff: { screenPoint in
                            appState.detachTabToNewWindow(
                                tabID: tab.id,
                                from: session.id,
                                at: screenPoint
                            )
                        }
                    )
                }
            }

            if showModeOverridePill {
                Divider()
                    .frame(height: 13)

                Button {
                    session.toggleMermaidModeForActiveTab()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.document.effectiveKind == .mermaid ? "Mermaid" : "Markdown")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help("Switch between Mermaid diagram and MultiMarkdown prose")
                .accessibilityIdentifier("toolbarModeSwitchButton")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .liquidGlassPill()
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .contextMenu {
            tabContextMenu(for: tab)
        }
        .animation(.easeInOut(duration: 0.2), value: tab.showUpdatedPulse)
        .animation(.easeInOut(duration: 0.14), value: isBeingDragged)
    }

    private var rightToolbarPill: some View {
        HStack(spacing: 4) {
            if let activeTab = session.activeTab {
                Button {
                    session.togglePresentationMode()
                } label: {
                    Image(systemName: session.isPresentationMode ? "play.rectangle.fill" : "play.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.isPresentationMode ? Color.accentColor : .primary)
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Presentation Mode (⌥⌘P)")
                .accessibilityIdentifier("toolbarPresentationButton")

                Button {
                    session.toggleRawSourceForActiveTab()
                } label: {
                    Image(systemName: activeTab.isShowingRawSource ? "eye" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(activeTab.isShowingRawSource ? Color.accentColor : .primary)
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(activeTab.isShowingRawSource ? "Show Rendered View (⌥⌘U)" : "Show Raw Source (⌥⌘U)")
                .accessibilityIdentifier("toolbarRawSourceButton")

                Button {
                    session.openActiveDocumentInExternalEditor()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open in External Editor (⌥⌘E)")
                .accessibilityIdentifier("toolbarExternalEditorButton")

                Divider()
                    .frame(height: 14)

                Button {
                    session.isFindBarVisible ? session.hideFindBar() : session.showFindBar()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Find in Document (⌘F)")
                .accessibilityIdentifier("toolbarFindButton")

                Divider()
                    .frame(height: 14)
            }

            Button {
                session.isThemePopoverPresented.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(hex: activeTheme.accentHex))
                        .frame(width: 8, height: 8)
                    Image(systemName: "paintpalette")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Theme & Glass Settings")
            .accessibilityIdentifier("toolbarThemeButton")
            .popover(isPresented: $session.isThemePopoverPresented, arrowEdge: .bottom) {
                ThemePopoverView(
                    options: Binding(
                        get: { appState.renderOptions },
                        set: { newValue in
                            appState.updateRenderOptions { $0 = newValue }
                        }
                    ),
                    onOptionsChanged: {}
                )
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .liquidGlassPill(interactive: true)
    }

    // MARK: - Multi-Tab Strip

    private var tabStripRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(session.tabs) { tab in
                    tabPill(for: tab)
                }
            }
            .padding(.horizontal, 14)
        }
        .coordinateSpace(name: "tabStripOverlay")
        .overlay(alignment: .leading) {
            if let insertionIndex = stripDropInsertionIndex,
               let indicatorX = insertionIndicatorX(for: insertionIndex) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5, height: 22)
                    .shadow(color: Color.accentColor.opacity(0.45), radius: 3)
                    .offset(x: indicatorX - 1.25)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .clipped()
        .overlay {
            TabStripDropOverlay(
                sessionID: session.id,
                orderedTabIDs: session.tabs.map(\.id),
                tabFrames: tabFrames,
                onInsertionIndexChanged: { newIndex in
                    stripDropInsertionIndex = newIndex
                },
                onDropTab: { payload, insertionIndex in
                    appState.moveTab(
                        tabID: payload.tabID,
                        from: payload.sourceSessionID,
                        to: session.id,
                        at: insertionIndex
                    )
                }
            )
        }
        .onChange(of: session.tabs.map(\.id)) { _, validIDs in
            let validSet = Set(validIDs)
            tabFrames = tabFrames.filter { validSet.contains($0.key) }
        }
        .animation(.easeInOut(duration: 0.12), value: stripDropInsertionIndex)
    }

    private func tabPill(for tab: DocumentTabState) -> some View {
        let isSelected = tab.id == session.activeTab?.id
        let isBeingDragged = TabDragCoordinator.shared.activeDrag?.tabID == tab.id

        return HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbolName(for: tab.document.effectiveKind))
                    .font(.system(size: 10.5))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                Text(tab.document.source.displayTitle)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)

                if tab.showUpdatedPulse {
                    Circle()
                        .fill(.green)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .overlay {
                TabDragSourceOverlay(
                    sessionID: session.id,
                    tabID: tab.id,
                    title: tab.document.source.displayTitle,
                    symbolName: symbolName(for: tab.document.effectiveKind),
                    isSelected: isSelected,
                    onClick: {
                        session.selectTab(tab.id)
                    },
                    onTearOff: { screenPoint in
                        appState.detachTabToNewWindow(
                            tabID: tab.id,
                            from: session.id,
                            at: screenPoint
                        )
                    }
                )
            }

            Button {
                session.closeTab(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .help("Close Tab (⌘W)")
        }
        .background {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor.opacity(0.18))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.accentColor.opacity(0.36), lineWidth: 0.75)
                    )
            } else {
                Capsule()
                    .fill(Color.primary.opacity(0.05))
            }
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("tabStripOverlay"))
        } action: { newFrame in
            tabFrames[tab.id] = newFrame
        }
        .contextMenu {
            tabContextMenu(for: tab)
        }
        .animation(.easeInOut(duration: 0.14), value: isBeingDragged)
    }

    @ViewBuilder
    private func tabContextMenu(for tab: DocumentTabState) -> some View {
        if let fileURL = tab.document.source.revealableFileURL {
            Button("Reveal in Finder") {
                session.revealURLInFinder(fileURL)
            }
            Divider()
        }

        Button("Move Tab to New Window") {
            appState.detachTabToNewWindow(tabID: tab.id, from: session.id, at: nil)
        }
        .disabled(!session.canDetachTabToNewWindow)

        let otherWindows = appState.windows.filter { $0.id != session.id }
        if !otherWindows.isEmpty {
            Menu("Move Tab to Window") {
                ForEach(Array(otherWindows.enumerated()), id: \.element.id) { index, targetSession in
                    Button(windowMenuLabel(for: targetSession, fallbackIndex: index + 1)) {
                        _ = appState.moveTab(
                            tabID: tab.id,
                            from: session.id,
                            to: targetSession.id,
                            at: nil
                        )
                    }
                }
            }
        }

        Divider()

        Button("Close Tab") {
            session.closeTab(tab.id)
        }

        Button("Close Other Tabs") {
            session.closeOtherTabs(keeping: tab.id)
        }
        .disabled(session.tabs.count <= 1)
    }

    private func windowMenuLabel(for targetSession: WindowSessionState, fallbackIndex: Int) -> String {
        if targetSession.tabs.count > 1 {
            return "\(targetSession.windowTitle) (\(targetSession.tabs.count) tabs)"
        }
        if targetSession.activeTab != nil || !targetSession.workspaceRoots.isEmpty {
            return targetSession.windowTitle
        }
        return "Window \(fallbackIndex) (Empty)"
    }

    private func insertionIndicatorX(for insertionIndex: Int) -> CGFloat? {
        guard !session.tabs.isEmpty else { return nil }
        if insertionIndex <= 0 {
            guard let firstFrame = tabFrames[session.tabs[0].id] else { return nil }
            return max(6, firstFrame.minX - 4)
        }
        if insertionIndex >= session.tabs.count {
            guard let lastFrame = tabFrames[session.tabs[session.tabs.count - 1].id] else { return nil }
            return lastFrame.maxX + 4
        }
        let prevFrame = tabFrames[session.tabs[insertionIndex - 1].id]
        let nextFrame = tabFrames[session.tabs[insertionIndex].id]
        if let prevFrame, let nextFrame {
            return (prevFrame.maxX + nextFrame.minX) * 0.5
        }
        if let nextFrame {
            return nextFrame.minX - 3
        }
        if let prevFrame {
            return prevFrame.maxX + 3
        }
        return nil
    }

    private var tabWindowDropHighlight: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 2.5)
                )
                .padding(4)

            Label("Drop to Move Tab Here", systemImage: "rectangle.stack.badge.plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .liquidGlassPill()
                .padding(.top, session.tabs.count > 1 ? 92 : 58)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .lineLimit(2)
            Spacer()
            Button {
                session.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 540)
        .liquidGlassPill()
        .padding(.bottom, 14)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("errorBanner")
    }

    // MARK: - Helpers

    private func symbolName(for kind: DocumentKind) -> String {
        switch kind {
        case .mermaid:
            return "point.3.connected.trianglepath.dotted"
        case .tabular:
            return "tablecells"
        case .markdown, .multiMarkdown:
            return "doc.text"
        }
    }

    private func parentFolderLabel(for source: DocumentSource) -> String? {
        guard case .file(let url) = source else { return nil }
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? nil : parent
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else if let str = item as? String {
                    resolvedURL = URL(string: str)
                } else {
                    resolvedURL = nil
                }

                guard let resolvedURL else { return }
                Task { @MainActor in
                    session.openURL(resolvedURL, inNewTab: true)
                }
            }
        }
        return accepted
    }

    // MARK: - Fallback Document Keyboard Navigation Monitor

    private func installWindowKeyMonitor() {
        removeWindowKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = session.hostWindow,
                  window.isKeyWindow,
                  !session.isAnyOverlayVisible,
                  !session.isThemePopoverPresented,
                  session.activeTab != nil else {
                return event
            }

            // Do not intercept when typing in a native text field or when WKWebView already has focus.
            if let responder = window.firstResponder {
                if responder is NSText || responder is NSTextView || responder is NSTextField {
                    return event
                }
                if let webView = session.activeTab?.webController.webView,
                   let view = responder as? NSView,
                   view === webView || view.isDescendant(of: webView) {
                    return event
                }
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.contains(.command) || flags.contains(.option) {
                return event
            }

            let chars = event.charactersIgnoringModifiers ?? ""
            let lower = chars.lowercased()

            // Ctrl+D / Ctrl+U
            if flags == .control {
                if lower == "d" {
                    session.scrollHalfPage(down: true)
                    return nil
                }
                if lower == "u" {
                    session.scrollHalfPage(down: false)
                    return nil
                }
                return event
            }

            switch event.keyCode {
            case 125: // Down
                session.scrollLines(dx: 0, dy: 72)
                return nil
            case 126: // Up
                session.scrollLines(dx: 0, dy: -72)
                return nil
            case 123: // Left
                session.scrollLines(dx: -72, dy: 0)
                return nil
            case 124: // Right
                session.scrollLines(dx: 72, dy: 0)
                return nil
            case 121: // PageDown
                session.scrollFullPage(down: true)
                return nil
            case 116: // PageUp
                session.scrollFullPage(down: false)
                return nil
            case 115: // Home
                session.scrollToTop()
                return nil
            case 119: // End
                session.scrollToBottom()
                return nil
            case 49: // Space
                session.scrollFullPage(down: !flags.contains(.shift))
                return nil
            default:
                break
            }

            if chars == "G" {
                lastGKeyTimestamp = 0
                session.scrollToBottom()
                return nil
            }

            if chars == "g" && flags.isEmpty {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastGKeyTimestamp <= 0.45 {
                    lastGKeyTimestamp = 0
                    session.scrollToTop()
                } else {
                    lastGKeyTimestamp = now
                }
                return nil
            }

            lastGKeyTimestamp = 0

            if flags.isEmpty {
                switch chars {
                case "j":
                    session.scrollLines(dx: 0, dy: 72)
                    return nil
                case "k":
                    session.scrollLines(dx: 0, dy: -72)
                    return nil
                case "h":
                    session.scrollLines(dx: -72, dy: 0)
                    return nil
                case "l":
                    session.scrollLines(dx: 72, dy: 0)
                    return nil
                case "d":
                    session.scrollHalfPage(down: true)
                    return nil
                case "u":
                    session.scrollHalfPage(down: false)
                    return nil
                case "]":
                    session.jumpToNextHeading()
                    return nil
                case "[":
                    session.jumpToPreviousHeading()
                    return nil
                case "/":
                    session.showFindBar()
                    return nil
                case "n":
                    if !session.findQuery.isEmpty {
                        session.findNext()
                        return nil
                    }
                default:
                    break
                }
            } else if chars == "N" {
                if !session.findQuery.isEmpty {
                    session.findPrevious()
                    return nil
                }
            }

            return event
        }
    }

    private func removeWindowKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

// MARK: - Focused Window Session Key

public struct FocusedWindowSessionKey: FocusedValueKey {
    public typealias Value = WindowSessionState
}

public extension FocusedValues {
    var windowSession: WindowSessionState? {
        get { self[FocusedWindowSessionKey.self] }
        set { self[FocusedWindowSessionKey.self] = newValue }
    }
}

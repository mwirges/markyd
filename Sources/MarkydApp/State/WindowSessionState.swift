import AppKit
import Foundation
import MarkydCore

@Observable
@MainActor
public final class DocumentTabState: Identifiable {
    public let id: UUID
    public var document: LoadedDocument
    public var tocItems: [TOCItem] = []
    public var activeHeadingID: String?
    public var showUpdatedPulse: Bool = false
    public var waitSentinelPath: String?
    public let webController: WebDocumentController

    private var fileWatcher: FileWatcher?
    private var pulseTask: Task<Void, Never>?
    private var didSignalWait = false

    public init(
        id: UUID = UUID(),
        document: LoadedDocument,
        waitSentinelPath: String? = nil,
        webEnvironment: WebEnvironment
    ) {
        self.id = id
        self.document = document
        self.waitSentinelPath = waitSentinelPath
        self.webController = WebDocumentController(environment: webEnvironment)
    }

    public func startWatchingIfNeeded(enabled: Bool, onChange: @escaping @MainActor () -> Void) {
        stopWatching()
        guard enabled else { return }
        guard case .file(let url) = document.source else { return }

        let watcher = FileWatcher(url: url, debounceInterval: 0.08) {
            Task { @MainActor in
                onChange()
            }
        }
        watcher.start()
        self.fileWatcher = watcher
    }

    public func stopWatching() {
        fileWatcher?.stop()
        fileWatcher = nil
    }

    public func triggerUpdatedPulse() {
        pulseTask?.cancel()
        showUpdatedPulse = true
        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.showUpdatedPulse = false
        }
    }

    public func signalWaitIfNeeded(using appState: AppState) {
        guard !didSignalWait, let waitSentinelPath else { return }
        didSignalWait = true
        appState.releaseWaitSentinel(waitSentinelPath)
        self.waitSentinelPath = nil
    }

    public func cleanup(appState: AppState) {
        pulseTask?.cancel()
        stopWatching()
        appState.webEnvironment.schemeHandler.unregisterDocument(token: document.token)
        webController.teardown()
        signalWaitIfNeeded(using: appState)
    }
}

@Observable
@MainActor
public final class WindowSessionState: Identifiable {
    public let id: UUID
    public unowned let appState: AppState

    public var tabs: [DocumentTabState] = []
    public var activeTabID: UUID?
    public var isSidebarVisible: Bool = false
    public var sidebarMode: SidebarMode = .outline
    public var workspaceRoot: WorkspaceNode?

    public var isFindBarVisible: Bool = false
    public var findQuery: String = ""
    public var findActiveIndex: Int = 0
    public var findTotalCount: Int = 0

    public var isQuickFilePickerVisible: Bool = false
    public var isCommandPaletteVisible: Bool = false
    public var quickPickerDirectoryURL: URL?

    public var isThemePopoverPresented: Bool = false
    public var errorMessage: String?

    public var isAnyOverlayVisible: Bool {
        isFindBarVisible || isQuickFilePickerVisible || isCommandPaletteVisible
    }

    public var defaultQuickPickerDirectoryURL: URL {
        if let activeTab, case .file(let url) = activeTab.document.source {
            return url.deletingLastPathComponent()
        }
        if let workspaceRoot {
            return workspaceRoot.url
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public weak var hostWindow: NSWindow?
    private var windowCloseObserver: NSObjectProtocol?
    private let wikilinkResolver = DefaultWorkspaceWikilinkResolver()

    public init(id: UUID = UUID(), appState: AppState) {
        self.id = id
        self.appState = appState
    }

    public var activeTab: DocumentTabState? {
        guard let activeTabID else { return tabs.first }
        return tabs.first(where: { $0.id == activeTabID }) ?? tabs.first
    }

    public var windowTitle: String {
        if let activeTab {
            return activeTab.document.source.displayTitle
        }
        if let workspaceRoot {
            return workspaceRoot.name
        }
        return "Markyd"
    }

    public func attachWindow(_ window: NSWindow) {
        if hostWindow === window { return }
        if let observer = windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
            windowCloseObserver = nil
        }

        hostWindow = window
        appState.noteFocusedWindow(self)

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWindowWillClose()
            }
        }
    }

    private func handleWindowWillClose() {
        cleanupAll()
        appState.removeWindowSession(self)
    }

    // MARK: - Opening Documents & Folders

    public func openURL(_ url: URL, overrideKind: DocumentKind? = nil, waitSentinelPath: String? = nil, inNewTab: Bool = true) {
        var isDir: ObjCBool = false
        let standardized = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue {
            openFolderURL(standardized)
            return
        }
        openFileURL(standardized, overrideKind: overrideKind, waitSentinelPath: waitSentinelPath, inNewTab: inNewTab)
    }

    public func openFileURL(
        _ url: URL,
        overrideKind: DocumentKind? = nil,
        waitSentinelPath: String? = nil,
        inNewTab: Bool = true
    ) {
        let standardized = url.standardizedFileURL
        do {
            let loaded = try DocumentLoader.load(url: standardized, overrideKind: overrideKind)
            appState.addRecentURL(standardized)
            errorMessage = nil

            if let existing = tabs.first(where: { $0.document.source.fileURL.standardizedFileURL == standardized }) {
                if let waitSentinelPath {
                    existing.waitSentinelPath = waitSentinelPath
                }
                existing.document = LoadedDocument(
                    token: existing.document.token,
                    source: loaded.source,
                    content: loaded.content,
                    detectedKind: loaded.detectedKind,
                    overrideKind: overrideKind ?? existing.document.overrideKind
                )
                activeTabID = existing.id
                renderTab(existing, preserveScroll: false)
                return
            }

            if !inNewTab, let current = activeTab {
                replaceTab(current, with: loaded, waitSentinelPath: waitSentinelPath)
            } else {
                appendAndActivateTab(loaded: loaded, waitSentinelPath: waitSentinelPath)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openStdin(
        id: UUID,
        title: String,
        tempURL: URL,
        overrideKind: DocumentKind? = nil,
        waitSentinelPath: String? = nil
    ) {
        do {
            let loaded = try DocumentLoader.loadStdin(
                id: id,
                title: title,
                tempURL: tempURL,
                overrideKind: overrideKind
            )
            errorMessage = nil
            appendAndActivateTab(loaded: loaded, waitSentinelPath: waitSentinelPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openFolderURL(_ url: URL) {
        let standardized = url.standardizedFileURL
        let rootNode = WorkspaceNode.scanDirectory(standardized)
        workspaceRoot = rootNode
        sidebarMode = .files
        isSidebarVisible = true
        appState.addRecentURL(standardized)

        if tabs.isEmpty, let firstFile = firstMarkdownFile(in: rootNode) {
            openFileURL(firstFile, inNewTab: true)
        }
    }

    public func refreshWorkspace() {
        guard let currentRoot = workspaceRoot?.url else { return }
        workspaceRoot = WorkspaceNode.scanDirectory(currentRoot)
    }

    private func firstMarkdownFile(in node: WorkspaceNode) -> URL? {
        if !node.isDirectory {
            return node.url
        }
        let readmeNames = ["readme.md", "readme.markdown", "index.md"]
        if let children = node.children {
            if let readme = children.first(where: { !$0.isDirectory && readmeNames.contains($0.name.lowercased()) }) {
                return readme.url
            }
            for child in children {
                if let found = firstMarkdownFile(in: child) {
                    return found
                }
            }
        }
        return nil
    }

    // MARK: - Tab Management

    public func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        if isFindBarVisible, !findQuery.isEmpty {
            activeTab?.webController.findInPage(query: findQuery, forward: true)
        } else {
            findActiveIndex = 0
            findTotalCount = 0
        }
        Task { @MainActor [weak self] in
            self?.focusActiveWebViewIfUnobstructed()
        }
    }

    public func selectNextTab() {
        guard tabs.count > 1, let activeTabID,
              let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        let next = (idx + 1) % tabs.count
        selectTab(tabs[next].id)
    }

    public func selectPreviousTab() {
        guard tabs.count > 1, let activeTabID,
              let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return
        }
        let prev = (idx - 1 + tabs.count) % tabs.count
        selectTab(tabs[prev].id)
    }

    public func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: index)
        removed.cleanup(appState: appState)

        if activeTabID == id {
            if tabs.isEmpty {
                activeTabID = nil
                isFindBarVisible = false
                findQuery = ""
                findActiveIndex = 0
                findTotalCount = 0
            } else {
                let nextIndex = min(index, tabs.count - 1)
                activeTabID = tabs[nextIndex].id
            }
        }
    }

    public func closeActiveTabOrWindow() {
        if tabs.count > 1, let activeTabID {
            closeTab(activeTabID)
        } else if let hostWindow {
            hostWindow.performClose(nil)
        } else if let activeTabID {
            closeTab(activeTabID)
        }
    }

    private func appendAndActivateTab(loaded: LoadedDocument, waitSentinelPath: String?) {
        let tab = DocumentTabState(
            document: loaded,
            waitSentinelPath: waitSentinelPath,
            webEnvironment: appState.webEnvironment
        )
        wireWebCallbacks(for: tab)
        appState.webEnvironment.schemeHandler.registerDocument(
            token: loaded.token,
            baseDirectory: loaded.source.baseDirectoryURL
        )

        tabs.append(tab)
        activeTabID = tab.id

        tab.startWatchingIfNeeded(enabled: appState.renderOptions.liveReloadEnabled) { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.reloadTab(tab, preserveScroll: true, showPulse: true)
        }

        renderTab(tab, preserveScroll: false)
    }

    private func replaceTab(_ tab: DocumentTabState, with loaded: LoadedDocument, waitSentinelPath: String?) {
        appState.webEnvironment.schemeHandler.unregisterDocument(token: tab.document.token)
        tab.stopWatching()
        tab.signalWaitIfNeeded(using: appState)

        tab.document = loaded
        tab.tocItems = []
        tab.activeHeadingID = nil
        tab.waitSentinelPath = waitSentinelPath

        appState.webEnvironment.schemeHandler.registerDocument(
            token: loaded.token,
            baseDirectory: loaded.source.baseDirectoryURL
        )

        tab.startWatchingIfNeeded(enabled: appState.renderOptions.liveReloadEnabled) { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.reloadTab(tab, preserveScroll: true, showPulse: true)
        }

        renderTab(tab, preserveScroll: false)
    }

    private func wireWebCallbacks(for tab: DocumentTabState) {
        tab.webController.onTOCUpdated = { [weak self, weak tab] items in
            guard let self, let tab else { return }
            tab.tocItems = items
            if self.activeTabID == tab.id,
               !items.isEmpty,
               self.workspaceRoot == nil,
               self.tabs.count == 1,
               !self.isSidebarVisible {
                // Keep outline effortlessly accessible when doc has structured headings.
                self.isSidebarVisible = items.count >= 2
            }
        }

        tab.webController.onActiveHeadingChanged = { [weak tab] headingID in
            tab?.activeHeadingID = headingID
        }

        tab.webController.onOpenLink = { [weak self, weak tab] href, kind, newTab in
            guard let self, let tab else { return }
            self.handleWebLink(href: href, kind: kind, newTab: newTab, from: tab)
        }

        tab.webController.onFindResults = { [weak self, weak tab] activeIndex, totalCount in
            guard let self, let tab, self.activeTabID == tab.id else { return }
            self.findActiveIndex = activeIndex
            self.findTotalCount = totalCount
        }

        tab.webController.onRenderError = { [weak self] message in
            self?.errorMessage = message
        }

        tab.webController.onOpenFind = { [weak self] in
            self?.showFindBar()
        }

        tab.webController.onDidDispatchRender = { [weak self, weak tab] in
            guard let self, let tab, self.activeTabID == tab.id else { return }
            self.focusActiveWebViewIfUnobstructed()
        }
    }

    private func handleWebLink(href: String, kind: WebLinkKind, newTab: Bool, from tab: DocumentTabState) {
        switch kind {
        case .external:
            if let url = URL(string: href) {
                NSWorkspace.shared.open(url)
            }

        case .localDocument:
            let baseDir = tab.document.source.baseDirectoryURL ?? workspaceRoot?.url
            let pathWithoutFragment = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
            if let resolved = LocalAssetSchemeHandler.resolveLocalPath(pathWithoutFragment, baseDirectory: baseDir),
               FileManager.default.fileExists(atPath: resolved.path) {
                openFileURL(resolved, inNewTab: newTab)
            } else if let resolved = wikilinkResolver.resolve(
                target: href,
                relativeTo: tab.document.source.fileURL,
                workspaceRoot: workspaceRoot?.url
            ) {
                openFileURL(resolved, inNewTab: newTab)
            } else {
                errorMessage = "Could not locate linked document: \(href)"
            }

        case .wikilink:
            if let resolved = wikilinkResolver.resolve(
                target: href,
                relativeTo: tab.document.source.fileURL,
                workspaceRoot: workspaceRoot?.url
            ) {
                openFileURL(resolved, inNewTab: newTab)
            } else {
                errorMessage = "Could not resolve wikilink: \(href)"
            }
        }
    }

    // MARK: - Rendering & Live Reload

    public func reloadActiveTab(preserveScroll: Bool = true) {
        guard let activeTab else { return }
        reloadTab(activeTab, preserveScroll: preserveScroll, showPulse: false)
    }

    private func reloadTab(_ tab: DocumentTabState, preserveScroll: Bool, showPulse: Bool) {
        do {
            let reloaded = try DocumentLoader.reload(tab.document)
            tab.document = reloaded
            errorMessage = nil
            renderTab(tab, preserveScroll: preserveScroll)
            if showPulse {
                tab.triggerUpdatedPulse()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func renderTab(_ tab: DocumentTabState, preserveScroll: Bool) {
        tab.webController.render(
            document: tab.document,
            options: appState.renderOptions,
            resolvedAppearance: appState.resolvedWebAppearance,
            preserveScroll: preserveScroll
        )
    }

    public func toggleMermaidModeForActiveTab() {
        guard let activeTab else { return }
        let nextKind: DocumentKind = activeTab.document.effectiveKind == .mermaid ? .multiMarkdown : .mermaid
        activeTab.document.overrideKind = nextKind
        renderTab(activeTab, preserveScroll: true)
    }

    public func applyThemeToAllTabs() {
        let appearance = appState.resolvedWebAppearance
        for tab in tabs {
            tab.webController.applyTheme(options: appState.renderOptions, resolvedAppearance: appearance)
        }
    }

    public func rerenderAllTabs(preserveScroll: Bool = true) {
        for tab in tabs {
            renderTab(tab, preserveScroll: preserveScroll)
        }
    }

    public func updateLiveReloadWatching() {
        let enabled = appState.renderOptions.liveReloadEnabled
        for tab in tabs {
            tab.startWatchingIfNeeded(enabled: enabled) { [weak self, weak tab] in
                guard let self, let tab else { return }
                self.reloadTab(tab, preserveScroll: true, showPulse: true)
            }
        }
    }

    // MARK: - Navigation, Sidebar & Find

    public func scrollToHeading(_ headingID: String) {
        activeTab?.activeHeadingID = headingID
        activeTab?.webController.scrollToHeading(id: headingID)
    }

    public func toggleSidebar() {
        isSidebarVisible.toggle()
    }

    public func toggleOutline() {
        if isSidebarVisible && sidebarMode == .outline {
            isSidebarVisible = false
        } else {
            sidebarMode = .outline
            isSidebarVisible = true
        }
    }

    public func showFindBar() {
        guard activeTab != nil else { return }
        isQuickFilePickerVisible = false
        isCommandPaletteVisible = false
        isThemePopoverPresented = false
        isFindBarVisible = true
        if !findQuery.isEmpty {
            activeTab?.webController.findInPage(query: findQuery, forward: true)
        }
    }

    public func hideFindBar() {
        isFindBarVisible = false
        findActiveIndex = 0
        findTotalCount = 0
        activeTab?.webController.clearFind()
        focusActiveWebViewIfUnobstructed()
    }

    public func showQuickFilePicker() {
        if isFindBarVisible {
            hideFindBar()
        }
        isCommandPaletteVisible = false
        isThemePopoverPresented = false
        quickPickerDirectoryURL = defaultQuickPickerDirectoryURL
        isQuickFilePickerVisible = true
    }

    public func showCommandPalette() {
        if isFindBarVisible {
            hideFindBar()
        }
        isQuickFilePickerVisible = false
        isThemePopoverPresented = false
        isCommandPaletteVisible = true
    }

    public func dismissAllOverlays() {
        if isFindBarVisible {
            hideFindBar()
        }
        isQuickFilePickerVisible = false
        isCommandPaletteVisible = false
        focusActiveWebViewIfUnobstructed()
    }

    public func focusActiveWebViewIfUnobstructed() {
        guard !isAnyOverlayVisible, !isThemePopoverPresented else { return }
        activeTab?.webController.focusIfPossible()
    }

    public func scrollLines(dx: Double, dy: Double) {
        activeTab?.webController.scrollBy(dx: dx, dy: dy)
    }

    public func scrollHalfPage(down: Bool) {
        activeTab?.webController.scrollPages(down ? 0.5 : -0.5)
    }

    public func scrollFullPage(down: Bool) {
        activeTab?.webController.scrollPages(down ? 0.85 : -0.85)
    }

    public func scrollToTop() {
        activeTab?.webController.scrollToEdge("top")
    }

    public func scrollToBottom() {
        activeTab?.webController.scrollToEdge("bottom")
    }

    public func jumpToNextHeading() {
        activeTab?.webController.jumpHeading(delta: 1)
    }

    public func jumpToPreviousHeading() {
        activeTab?.webController.jumpHeading(delta: -1)
    }

    public func updateFindQuery(_ query: String) {
        findQuery = query
        if query.isEmpty {
            findActiveIndex = 0
            findTotalCount = 0
            activeTab?.webController.clearFind()
        } else {
            activeTab?.webController.findInPage(query: query, forward: true)
        }
    }

    public func findNext() {
        guard !findQuery.isEmpty else { return }
        activeTab?.webController.findInPage(query: findQuery, forward: true)
    }

    public func findPrevious() {
        guard !findQuery.isEmpty else { return }
        activeTab?.webController.findInPage(query: findQuery, forward: false)
    }

    public func revealActiveDocumentInFinder() {
        if let activeTab {
            NSWorkspace.shared.activateFileViewerSelecting([activeTab.document.source.fileURL])
        } else if let workspaceRoot {
            NSWorkspace.shared.activateFileViewerSelecting([workspaceRoot.url])
        }
    }

    public func cleanupAll() {
        if let observer = windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
            windowCloseObserver = nil
        }
        for tab in tabs {
            tab.cleanup(appState: appState)
        }
        tabs.removeAll()
        activeTabID = nil
    }
}

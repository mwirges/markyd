import AppKit
import Foundation
import MarkydCore
import UniformTypeIdentifiers

@Observable
@MainActor
public final class DocumentTabState: Identifiable {
    public let id: UUID
    public var document: LoadedDocument
    public var tocItems: [TOCItem] = []
    public var activeHeadingID: String?
    public var showUpdatedPulse: Bool = false
    public var waitSentinelPath: String?
    public var history = NavigationHistory()
    public var isShowingRawSource: Bool = false
    public var annotations: [AnnotationAnchor] = []
    public var selectedAnnotationID: UUID?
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
    public var workspaceRoots: [WorkspaceNode] = []

    public var workspaceRoot: WorkspaceNode? {
        workspaceRoots.first
    }

    public var workspaceRootURLs: [URL] {
        workspaceRoots.map(\.url)
    }

    public var hasWorkspaceFolders: Bool {
        !workspaceRoots.isEmpty
    }

    public var isFindBarVisible: Bool = false
    public var findQuery: String = ""
    public var findActiveIndex: Int = 0
    public var findTotalCount: Int = 0

    public var isQuickFilePickerVisible: Bool = false
    public var isCommandPaletteVisible: Bool = false
    public var isWorkspaceSearchVisible: Bool = false
    public var quickPickerDirectoryURL: URL?

    public var isPresentationMode: Bool = false
    public var presentationDeck: SlideDeckDescriptor?
    public var currentSlideIndex: Int = 0
    public var showSpeakerNotes: Bool = false

    public var isThemePopoverPresented: Bool = false
    public var errorMessage: String?

    public var isAnyOverlayVisible: Bool {
        isFindBarVisible || isQuickFilePickerVisible || isCommandPaletteVisible || isWorkspaceSearchVisible || isPresentationMode
    }

    public var canNavigateBack: Bool {
        activeTab?.history.canGoBack ?? false
    }

    public var canNavigateForward: Bool {
        activeTab?.history.canGoForward ?? false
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
        if workspaceRoots.count == 1 {
            return workspaceRoots[0].name
        }
        if workspaceRoots.count > 1 {
            return "\(workspaceRoots[0].name) (+\(workspaceRoots.count - 1))"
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
        inNewTab: Bool = true,
        initialFragment: String? = nil,
        initialScrollLine: Int? = nil,
        recordHistory: Bool = true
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
                existing.isShowingRawSource = false
                existing.annotations = appState.annotationRepository.load(for: standardized)
                if recordHistory {
                    existing.history.visit(NavigationLocation(url: standardized, fragment: initialFragment))
                }
                activeTabID = existing.id
                let savedScrollY = (initialFragment == nil && initialScrollLine == nil)
                    ? appState.readingPosition(for: standardized)
                    : nil
                renderTab(
                    existing,
                    preserveScroll: false,
                    initialFragment: initialFragment,
                    initialScrollLine: initialScrollLine,
                    initialScrollY: savedScrollY
                )
                return
            }

            if !inNewTab, let current = activeTab {
                replaceTab(
                    current,
                    with: loaded,
                    waitSentinelPath: waitSentinelPath,
                    initialFragment: initialFragment,
                    initialScrollLine: initialScrollLine,
                    recordHistory: recordHistory
                )
            } else {
                appendAndActivateTab(
                    loaded: loaded,
                    waitSentinelPath: waitSentinelPath,
                    initialFragment: initialFragment,
                    initialScrollLine: initialScrollLine
                )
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
        openFolderURLs([url])
    }

    public func openFolderURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        var firstAddedNode: WorkspaceNode?
        for url in urls {
            let standardized = url.standardizedFileURL
            let rootNode = WorkspaceNode.scanDirectory(standardized)
            if let existingIndex = workspaceRoots.firstIndex(where: { $0.url.standardizedFileURL == standardized }) {
                workspaceRoots[existingIndex] = rootNode
            } else {
                workspaceRoots.append(rootNode)
                if firstAddedNode == nil {
                    firstAddedNode = rootNode
                }
            }
            appState.addRecentURL(standardized)
        }

        sidebarMode = .files
        isSidebarVisible = true
        appState.scheduleSessionSave()

        if tabs.isEmpty {
            let candidateNodes = firstAddedNode.map { [$0] } ?? workspaceRoots
            for node in candidateNodes {
                if let firstFile = firstMarkdownFile(in: node) {
                    openFileURL(firstFile, inNewTab: true)
                    break
                }
            }
        }
    }

    public func removeFolderURL(_ url: URL) {
        let standardized = url.standardizedFileURL
        workspaceRoots.removeAll { $0.url.standardizedFileURL == standardized }
        appState.scheduleSessionSave()
    }

    public func refreshFolderURL(_ url: URL) {
        let standardized = url.standardizedFileURL
        guard let index = workspaceRoots.firstIndex(where: { $0.url.standardizedFileURL == standardized }) else {
            return
        }
        workspaceRoots[index] = WorkspaceNode.scanDirectory(standardized)
    }

    public func refreshWorkspace() {
        workspaceRoots = workspaceRoots.map { WorkspaceNode.scanDirectory($0.url) }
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

    public var canDetachTabToNewWindow: Bool {
        tabs.count > 1 || !workspaceRoots.isEmpty
    }

    public func closeOtherTabs(keeping tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        let tabsToClose = tabs.filter { $0.id != tabID }
        for tab in tabsToClose {
            tab.cleanup(appState: appState)
        }
        tabs.removeAll { $0.id != tabID }
        activeTabID = tabID
        appState.scheduleSessionSave()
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

    /// Removes a tab from this window WITHOUT tearing down its `WKWebView`, scheme token,
    /// or CLI wait sentinel so it can be attached live to another window.
    public func detachTab(_ tabID: UUID) -> DocumentTabState? {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return nil }
        let detached = tabs.remove(at: index)
        detached.stopWatching()
        detached.webController.webView.removeFromSuperview()

        if activeTabID == tabID {
            if tabs.isEmpty {
                activeTabID = nil
                isFindBarVisible = false
                findQuery = ""
                findActiveIndex = 0
                findTotalCount = 0
                if isPresentationMode {
                    exitPresentationMode()
                }
            } else {
                let nextIndex = min(index, tabs.count - 1)
                activeTabID = tabs[nextIndex].id
                if isFindBarVisible, !findQuery.isEmpty {
                    activeTab?.webController.findInPage(query: findQuery, forward: true)
                } else {
                    findActiveIndex = 0
                    findTotalCount = 0
                }
            }
        }

        appState.scheduleSessionSave()
        return detached
    }

    /// Attaches a previously detached live tab into this window, deduplicating by standardized file URL.
    public func attachExistingTab(
        _ tab: DocumentTabState,
        at insertionIndex: Int? = nil,
        activate: Bool = true
    ) {
        if case .file(let incomingURL) = tab.document.source {
            let standardized = incomingURL.standardizedFileURL
            if let existing = tabs.first(where: { candidate in
                if case .file(let candidateURL) = candidate.document.source {
                    return candidateURL.standardizedFileURL == standardized
                }
                return false
            }) {
                if existing.id != tab.id {
                    tab.cleanup(appState: appState)
                }
                if activate && isPresentationMode {
                    exitPresentationMode()
                }
                selectTab(existing.id)
                appState.scheduleSessionSave()
                return
            }
        }

        if tabs.contains(where: { $0.id == tab.id }) {
            if activate {
                if isPresentationMode {
                    exitPresentationMode()
                }
                selectTab(tab.id)
            }
            return
        }

        if let insertionIndex {
            let clamped = max(0, min(insertionIndex, tabs.count))
            tabs.insert(tab, at: clamped)
        } else {
            tabs.append(tab)
        }

        wireWebCallbacks(for: tab)
        tab.startWatchingIfNeeded(enabled: appState.renderOptions.liveReloadEnabled) { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.reloadTab(tab, preserveScroll: true, showPulse: true)
        }

        if activate || activeTabID == nil {
            if isPresentationMode {
                exitPresentationMode()
            }
            activeTabID = tab.id
            if isFindBarVisible, !findQuery.isEmpty {
                tab.webController.findInPage(query: findQuery, forward: true)
            } else {
                findActiveIndex = 0
                findTotalCount = 0
            }
            Task { @MainActor [weak self] in
                self?.focusActiveWebViewIfUnobstructed()
            }
        }

        appState.scheduleSessionSave()
    }

    /// Reorders a tab within this window to `targetIndex` (clamped to valid tab indices).
    public func reorderTab(_ tabID: UUID, toIndex targetIndex: Int) {
        guard let currentIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let clampedTarget = max(0, min(targetIndex, tabs.count - 1))
        guard currentIndex != clampedTarget else { return }

        let moved = tabs.remove(at: currentIndex)
        tabs.insert(moved, at: clampedTarget)
        appState.scheduleSessionSave()
    }

    private func appendAndActivateTab(
        loaded: LoadedDocument,
        waitSentinelPath: String?,
        initialFragment: String? = nil,
        initialScrollLine: Int? = nil
    ) {
        let tab = DocumentTabState(
            document: loaded,
            waitSentinelPath: waitSentinelPath,
            webEnvironment: appState.webEnvironment
        )
        if case .file(let url) = loaded.source {
            tab.history.reset(to: NavigationLocation(url: url, fragment: initialFragment))
            tab.annotations = appState.annotationRepository.load(for: url)
        }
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

        let savedScrollY: Double? = {
            guard initialFragment == nil && initialScrollLine == nil,
                  case .file(let url) = loaded.source else {
                return nil
            }
            return appState.readingPosition(for: url)
        }()

        renderTab(
            tab,
            preserveScroll: false,
            initialFragment: initialFragment,
            initialScrollLine: initialScrollLine,
            initialScrollY: savedScrollY
        )
        appState.scheduleSessionSave()
    }

    private func replaceTab(
        _ tab: DocumentTabState,
        with loaded: LoadedDocument,
        waitSentinelPath: String?,
        initialFragment: String? = nil,
        initialScrollLine: Int? = nil,
        recordHistory: Bool = true
    ) {
        appState.webEnvironment.schemeHandler.unregisterDocument(token: tab.document.token)
        tab.stopWatching()
        tab.signalWaitIfNeeded(using: appState)

        tab.document = loaded
        tab.tocItems = []
        tab.activeHeadingID = nil
        tab.isShowingRawSource = false
        tab.selectedAnnotationID = nil
        tab.waitSentinelPath = waitSentinelPath
        if case .file(let url) = loaded.source {
            tab.annotations = appState.annotationRepository.load(for: url)
            if recordHistory {
                tab.history.visit(NavigationLocation(url: url, fragment: initialFragment))
            }
        } else {
            tab.annotations = []
        }

        appState.webEnvironment.schemeHandler.registerDocument(
            token: loaded.token,
            baseDirectory: loaded.source.baseDirectoryURL
        )

        tab.startWatchingIfNeeded(enabled: appState.renderOptions.liveReloadEnabled) { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.reloadTab(tab, preserveScroll: true, showPulse: true)
        }

        let savedScrollY: Double? = {
            guard initialFragment == nil && initialScrollLine == nil,
                  case .file(let url) = loaded.source else {
                return nil
            }
            return appState.readingPosition(for: url)
        }()

        renderTab(
            tab,
            preserveScroll: false,
            initialFragment: initialFragment,
            initialScrollLine: initialScrollLine,
            initialScrollY: savedScrollY
        )
        appState.scheduleSessionSave()
    }

    private func wireWebCallbacks(for tab: DocumentTabState) {
        tab.webController.onTOCUpdated = { [weak self, weak tab] items in
            guard let self, let tab else { return }
            tab.tocItems = items
            if self.activeTabID == tab.id,
               !items.isEmpty,
               self.workspaceRoots.isEmpty,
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

        tab.webController.onCreateAnnotation = { [weak self, weak tab] sourceLine, selectedText in
            guard let self, let tab, case .file(let url) = tab.document.source else { return }
            let anchor = AnnotationAnchor(sourceLine: sourceLine, selectedText: selectedText, note: "")
            tab.annotations = self.appState.annotationRepository.add(anchor, for: url)
            tab.selectedAnnotationID = anchor.id
            tab.webController.applyAnnotations(tab.annotations)
            self.sidebarMode = .annotations
            self.isSidebarVisible = true
        }

        tab.webController.onAnnotationSelected = { [weak self, weak tab] id in
            guard let self, let tab else { return }
            tab.selectedAnnotationID = id
            self.sidebarMode = .annotations
            self.isSidebarVisible = true
        }

        tab.webController.onScrollPositionChanged = { [weak self, weak tab] scrollY in
            guard let self, let tab else { return }
            self.appState.recordReadingPosition(scrollY, for: tab.document.source)
        }

        tab.webController.canRevealInFinder = { [weak tab] in
            tab?.document.source.revealableFileURL != nil
        }

        tab.webController.onRevealInFinder = { [weak self, weak tab] in
            guard let self, let url = tab?.document.source.revealableFileURL else { return }
            self.revealURLInFinder(url)
        }
    }

    private func handleWebLink(href: String, kind: WebLinkKind, newTab: Bool, from tab: DocumentTabState) {
        switch kind {
        case .external:
            if let url = URL(string: href) {
                NSWorkspace.shared.open(url)
            }

        case .localDocument:
            let fragment = DefaultWorkspaceWikilinkResolver.extractFragment(from: href)
            let pathWithoutFragment = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
            if pathWithoutFragment.isEmpty, let fragment {
                if case .file(let currentURL) = tab.document.source {
                    tab.history.visit(NavigationLocation(url: currentURL, fragment: fragment))
                }
                tab.webController.scrollToHeading(id: fragment)
                return
            }

            var baseCandidates: [URL] = []
            if let tabBaseDir = tab.document.source.baseDirectoryURL {
                baseCandidates.append(tabBaseDir)
            }
            baseCandidates.append(contentsOf: workspaceRootURLs)

            var resolvedDirect: URL?
            for baseDir in baseCandidates {
                if let candidate = LocalAssetSchemeHandler.resolveLocalPath(pathWithoutFragment, baseDirectory: baseDir),
                   FileManager.default.fileExists(atPath: candidate.path) {
                    resolvedDirect = candidate
                    break
                }
            }

            if let resolved = resolvedDirect {
                openFileURL(resolved, inNewTab: newTab, initialFragment: fragment)
            } else if let resolved = wikilinkResolver.resolve(
                target: href,
                relativeTo: tab.document.source.fileURL,
                workspaceRoots: workspaceRootURLs
            ) {
                openFileURL(resolved, inNewTab: newTab, initialFragment: fragment)
            } else {
                errorMessage = "Could not locate linked document: \(href)"
            }

        case .wikilink:
            let fragment = DefaultWorkspaceWikilinkResolver.extractFragment(from: href)
            if let resolved = wikilinkResolver.resolve(
                target: href,
                relativeTo: tab.document.source.fileURL,
                workspaceRoots: workspaceRootURLs
            ) {
                if !newTab,
                   case .file(let currentURL) = tab.document.source,
                   currentURL.standardizedFileURL == resolved.standardizedFileURL,
                   let fragment {
                    tab.history.visit(NavigationLocation(url: resolved, fragment: fragment))
                    tab.webController.scrollToHeading(id: fragment)
                } else {
                    openFileURL(resolved, inNewTab: newTab, initialFragment: fragment)
                }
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

    public func renderTab(
        _ tab: DocumentTabState,
        preserveScroll: Bool,
        initialFragment: String? = nil,
        initialScrollLine: Int? = nil,
        initialScrollY: Double? = nil
    ) {
        let renderDocument: LoadedDocument
        if tab.document.effectiveKind == .markdown || tab.document.effectiveKind == .multiMarkdown {
            let expanded = DocumentTransclusionResolver.expand(
                content: tab.document.content,
                documentURL: tab.document.source.fileURL,
                workspaceRoots: workspaceRootURLs,
                wikilinkResolver: wikilinkResolver
            )
            renderDocument = LoadedDocument(
                token: tab.document.token,
                source: tab.document.source,
                content: expanded,
                detectedKind: tab.document.detectedKind,
                overrideKind: tab.document.overrideKind
            )
        } else {
            renderDocument = tab.document
        }

        tab.webController.render(
            document: renderDocument,
            options: appState.renderOptions,
            resolvedAppearance: appState.resolvedWebAppearance,
            preserveScroll: preserveScroll,
            initialFragment: initialFragment,
            initialScrollLine: initialScrollLine,
            initialScrollY: initialScrollY,
            presentationMode: false,
            annotations: tab.annotations
        )
    }

    // MARK: - Copy Actions

    public func copyMarkdownSource() {
        guard let activeTab else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(activeTab.document.content, forType: .string)
    }

    public func copyRenderedRichText() {
        guard let activeTab else { return }
        let docTitle = activeTab.document.source.displayTitle
        Task { @MainActor [weak self] in
            guard let payload = await activeTab.webController.requestExportPayload() else {
                self?.errorMessage = "Could not capture rendered document content."
                return
            }
            let wrappedHTML = """
            <!DOCTYPE html>
            <html><head><meta charset="utf-8"><title>\(docTitle)</title></head>
            <body>\(payload.html)</body></html>
            """
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(payload.plainText, forType: .string)
            if let htmlData = wrappedHTML.data(using: .utf8) {
                pasteboard.setData(htmlData, forType: .html)
                if let attr = try? NSAttributedString(
                    data: htmlData,
                    options: [
                        .documentType: NSAttributedString.DocumentType.html,
                        .characterEncoding: String.Encoding.utf8.rawValue
                    ],
                    documentAttributes: nil
                ),
                   let rtfData = try? attr.data(
                    from: NSRange(location: 0, length: attr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                   ) {
                    pasteboard.setData(rtfData, forType: .rtf)
                }
            }
        }
    }

    // MARK: - Presentation Mode

    public func togglePresentationMode() {
        if isPresentationMode {
            exitPresentationMode()
        } else {
            enterPresentationMode()
        }
    }

    public func enterPresentationMode() {
        guard let activeTab else { return }
        let expandedContent: String
        if activeTab.document.effectiveKind == .markdown || activeTab.document.effectiveKind == .multiMarkdown {
            expandedContent = DocumentTransclusionResolver.expand(
                content: activeTab.document.content,
                documentURL: activeTab.document.source.fileURL,
                workspaceRoots: workspaceRootURLs,
                wikilinkResolver: wikilinkResolver
            )
        } else {
            expandedContent = activeTab.document.content
        }
        let deck = SlideDeckParser.parseSlides(from: expandedContent)
        guard !deck.slides.isEmpty else {
            errorMessage = "No slides found in this document."
            return
        }
        dismissAllOverlays()
        presentationDeck = deck
        currentSlideIndex = 0
        showSpeakerNotes = false
        isPresentationMode = true
    }

    public func exitPresentationMode() {
        isPresentationMode = false
        presentationDeck = nil
        currentSlideIndex = 0
        showSpeakerNotes = false
        focusActiveWebViewIfUnobstructed()
    }

    public func nextSlide() {
        guard let deck = presentationDeck, currentSlideIndex + 1 < deck.slides.count else { return }
        currentSlideIndex += 1
    }

    public func previousSlide() {
        guard currentSlideIndex > 0 else { return }
        currentSlideIndex -= 1
    }

    public func goToSlide(_ index: Int) {
        guard let deck = presentationDeck, !deck.slides.isEmpty else { return }
        currentSlideIndex = max(0, min(deck.slides.count - 1, index))
    }

    // MARK: - Annotations

    public func selectAnnotation(_ anchor: AnnotationAnchor) {
        guard let tab = activeTab else { return }
        tab.selectedAnnotationID = anchor.id
        if tab.isShowingRawSource {
            tab.isShowingRawSource = false
        }
        tab.webController.scrollToSourceLine(anchor.sourceLine)
    }

    public func updateAnnotationNote(id: UUID, note: String) {
        guard let tab = activeTab, case .file(let url) = tab.document.source else { return }
        tab.annotations = appState.annotationRepository.updateNote(id: id, note: note, for: url)
        tab.webController.applyAnnotations(tab.annotations)
    }

    public func deleteAnnotation(id: UUID) {
        guard let tab = activeTab, case .file(let url) = tab.document.source else { return }
        tab.annotations = appState.annotationRepository.remove(id: id, for: url)
        if tab.selectedAnnotationID == id {
            tab.selectedAnnotationID = nil
        }
        tab.webController.applyAnnotations(tab.annotations)
    }

    public func navigateBack() {
        guard let tab = activeTab, let destination = tab.history.goBack() else { return }
        tab.isShowingRawSource = false
        if case .file(let currentURL) = tab.document.source,
           currentURL.standardizedFileURL == destination.url.standardizedFileURL {
            if let fragment = destination.fragment {
                tab.webController.scrollToHeading(id: fragment)
            } else {
                tab.webController.scrollToEdge("top")
            }
            return
        }
        openFileURL(
            destination.url,
            inNewTab: false,
            initialFragment: destination.fragment,
            recordHistory: false
        )
    }

    public func navigateForward() {
        guard let tab = activeTab, let destination = tab.history.goForward() else { return }
        tab.isShowingRawSource = false
        if case .file(let currentURL) = tab.document.source,
           currentURL.standardizedFileURL == destination.url.standardizedFileURL {
            if let fragment = destination.fragment {
                tab.webController.scrollToHeading(id: fragment)
            } else {
                tab.webController.scrollToEdge("top")
            }
            return
        }
        openFileURL(
            destination.url,
            inNewTab: false,
            initialFragment: destination.fragment,
            recordHistory: false
        )
    }

    public func toggleRawSourceForActiveTab() {
        activeTab?.isShowingRawSource.toggle()
    }

    public func openActiveDocumentInExternalEditor() {
        guard let activeTab else { return }
        let fileURL = activeTab.document.source.fileURL

        if let preferred = appState.renderOptions.preferredEditorApp?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !preferred.isEmpty {
            let appURL = URL(fileURLWithPath: preferred)
            if FileManager.default.fileExists(atPath: appURL.path) {
                NSWorkspace.shared.open(
                    [fileURL],
                    withApplicationAt: appURL,
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return
            }
            if let resolvedApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: preferred) {
                NSWorkspace.shared.open(
                    [fileURL],
                    withApplicationAt: resolvedApp,
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return
            }
        }

        let env = ProcessInfo.processInfo.environment
        for key in ["VISUAL", "EDITOR"] {
            if let editorCmd = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !editorCmd.isEmpty {
                let parts = editorCmd.split(separator: " ").map(String.init)
                if let exe = parts.first {
                    let candidateApp = NSWorkspace.shared.fullPath(forApplication: exe)
                    if let candidateApp {
                        NSWorkspace.shared.open(
                            [fileURL],
                            withApplicationAt: URL(fileURLWithPath: candidateApp),
                            configuration: NSWorkspace.OpenConfiguration()
                        )
                        return
                    }
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = parts + [fileURL.path]
                    if (try? proc.run()) != nil {
                        return
                    }
                }
            }
        }

        let selfBundleID = Bundle.main.bundleIdentifier
        if let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: fileURL),
           Bundle(url: defaultApp)?.bundleIdentifier != selfBundleID {
            NSWorkspace.shared.open(
                [fileURL],
                withApplicationAt: defaultApp,
                configuration: NSWorkspace.OpenConfiguration()
            )
            return
        }

        if let textEditURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open(
                [fileURL],
                withApplicationAt: textEditURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
            return
        }

        errorMessage = "No external editor could be located for \(fileURL.lastPathComponent)."
    }

    public func printActiveDocument() {
        guard let activeTab else { return }
        if activeTab.isShowingRawSource {
            activeTab.isShowingRawSource = false
        }
        activeTab.webController.presentPrintPanel(on: hostWindow)
    }

    public func exportActiveDocument(format: ExportFormat) {
        guard let activeTab else { return }
        if activeTab.isShowingRawSource {
            activeTab.isShowingRawSource = false
        }

        let baseName = activeTab.document.source.fileURL
            .deletingPathExtension()
            .lastPathComponent
        let cleanBase = baseName.isEmpty ? "Document" : baseName

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        switch format {
        case .pdf:
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = "\(cleanBase).pdf"
            panel.title = "Export as PDF"
        case .standaloneHTML:
            panel.allowedContentTypes = [.html]
            panel.nameFieldStringValue = "\(cleanBase).html"
            panel.title = "Export as Standalone HTML"
        case .mermaidSVG:
            panel.allowedContentTypes = [.svg]
            panel.nameFieldStringValue = "\(cleanBase).svg"
            panel.title = "Export Mermaid SVG"
        }

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        let exporter = MarkydDocumentExporter(
            webController: activeTab.webController,
            themeId: appState.renderOptions.themeId,
            appearance: appState.resolvedWebAppearance,
            customCSS: UserCSSSanitizer.loadSanitizedCSS(from: appState.renderOptions.customCSSPath)
        )
        let document = activeTab.document

        Task { @MainActor [weak self] in
            do {
                try await exporter.export(
                    document: document,
                    renderedHTML: "",
                    format: format,
                    to: destinationURL
                )
            } catch {
                self?.errorMessage = error.localizedDescription
            }
        }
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
        isWorkspaceSearchVisible = false
        isThemePopoverPresented = false
        quickPickerDirectoryURL = defaultQuickPickerDirectoryURL
        isQuickFilePickerVisible = true
    }

    public func showCommandPalette() {
        if isFindBarVisible {
            hideFindBar()
        }
        isQuickFilePickerVisible = false
        isWorkspaceSearchVisible = false
        isThemePopoverPresented = false
        isCommandPaletteVisible = true
    }

    public func showWorkspaceSearch() {
        if isFindBarVisible {
            hideFindBar()
        }
        isQuickFilePickerVisible = false
        isCommandPaletteVisible = false
        isThemePopoverPresented = false
        isWorkspaceSearchVisible = true
    }

    public func dismissAllOverlays() {
        if isFindBarVisible {
            hideFindBar()
        }
        isQuickFilePickerVisible = false
        isCommandPaletteVisible = false
        isWorkspaceSearchVisible = false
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

    public func revealURLInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url.standardizedFileURL])
    }

    public func revealActiveDocumentInFinder() {
        if let fileURL = activeTab?.document.source.revealableFileURL {
            revealURLInFinder(fileURL)
        } else if let firstRoot = workspaceRoots.first {
            revealURLInFinder(firstRoot.url)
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

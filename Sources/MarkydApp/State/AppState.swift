import AppKit
import Foundation
import MarkydCore
import SwiftUI
import UniformTypeIdentifiers

@Observable
@MainActor
public final class AppState {
    public static let shared = AppState()

    private enum DefaultsKey {
        static let renderOptions = "com.bitwarehouse.markyd.renderOptions"
        static let recentPaths = "com.bitwarehouse.markyd.recentPaths"
    }

    public var renderOptions: RenderOptions
    public var recentURLs: [URL]
    public var cliInstallStatus: CLIInstallStatus
    public var cliActionFeedback: String?

    public let webEnvironment = WebEnvironment()
    public let annotationRepository = AnnotationRepository()
    public let sessionStore = SessionPersistenceStore()
    public var readingPositions: [String: Double] = [:]
    public var windows: [WindowSessionState] = []
    public weak var focusedWindowSession: WindowSessionState?

    private var managedWindows: [UUID: NSWindow] = [:]
    private var waitReferenceCounts: [String: Int] = [:]
    private var appearanceObservation: NSKeyValueObservation?
    private var sessionSaveTask: Task<Void, Never>?

    private init() {
        self.renderOptions = Self.loadRenderOptions()
        self.recentURLs = Self.loadRecentURLs()
        self.cliInstallStatus = CLIInstaller.status()
        self.readingPositions = sessionStore.load()?.readingPositions ?? [:]
        observeSystemAppearance()
    }

    public var resolvedWebAppearance: String {
        switch renderOptions.appearance {
        case .light:
            return "light"
        case .dark:
            return "dark"
        case .system:
            let match = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return match == .darkAqua ? "dark" : "light"
        }
    }

    public var activeWindowSession: WindowSessionState? {
        if let focusedWindowSession,
           windows.contains(where: { $0.id == focusedWindowSession.id }) {
            return focusedWindowSession
        }
        return windows.first
    }

    // MARK: - Window Lifecycle

    public func noteFocusedWindow(_ session: WindowSessionState) {
        focusedWindowSession = session
    }

    public func removeWindowSession(_ session: WindowSessionState) {
        windows.removeAll { $0.id == session.id }
        managedWindows.removeValue(forKey: session.id)
        if focusedWindowSession?.id == session.id {
            focusedWindowSession = windows.first
        }
    }

    @discardableResult
    public func openManagedWindow() -> WindowSessionState {
        let session = WindowSessionState(appState: self)
        windows.append(session)
        focusedWindowSession = session

        let rootView = GlassWindowRoot(appState: self, session: session)
            .focusedSceneValue(\.windowSession, session)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = false
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 540)
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 1040, height: 740))
        window.center()

        session.attachWindow(window)
        managedWindows[session.id] = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return session
    }

    private func targetWindowSession(newWindow: Bool) -> WindowSessionState {
        if !newWindow, let existing = activeWindowSession {
            existing.hostWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return existing
        }

        return openManagedWindow()
    }

    // MARK: - Incoming Opens & CLI IPC

    public func handleOpenURLs(_ urls: [URL]) {
        var fileURLs: [URL] = []

        for url in urls {
            if url.scheme?.lowercased() == CLIProtocol.urlScheme {
                handleCustomSchemeURL(url)
            } else if url.isFileURL {
                fileURLs.append(url)
            }
        }

        guard !fileURLs.isEmpty else { return }
        let session = targetWindowSession(newWindow: false)
        for url in fileURLs {
            session.openURL(url, inNewTab: true)
        }
    }

    private func handleCustomSchemeURL(_ url: URL) {
        guard url.host?.lowercased() == "open",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let reqID = components.queryItems?.first(where: { $0.name == "req" })?.value,
              let request = CLIProtocol.readAndConsumeRequest(id: reqID) else {
            return
        }
        handleCLIRequest(request)
    }

    public func handleCLIRequest(_ request: CLIRequest) {
        if let themeId = request.themeId,
           ThemePreset.all.contains(where: { $0.id == themeId }) {
            updateRenderOptions { $0.themeId = themeId }
        }

        let session = targetWindowSession(newWindow: request.newWindow)

        if let waitPath = request.waitSentinelPath, !waitPath.isEmpty {
            let openCount = request.paths.count + (request.stdinBufferPath != nil ? 1 : 0)
            if openCount == 0 {
                CLIProtocol.signalWaitComplete(sentinelPath: waitPath)
            }
        }

        if let stdinPath = request.stdinBufferPath {
            let tempURL = URL(fileURLWithPath: stdinPath)
            registerWaitSentinel(request.waitSentinelPath)
            session.openStdin(
                id: UUID(),
                title: request.stdinTitle ?? "stdin",
                tempURL: tempURL,
                overrideKind: request.mode,
                waitSentinelPath: request.waitSentinelPath
            )
        }

        for rawPath in request.paths {
            let fileURL = URL(fileURLWithPath: rawPath)
            var isDir: ObjCBool = false
            let isDirectory = FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir) && isDir.boolValue
            let sentinel = isDirectory ? nil : request.waitSentinelPath
            if sentinel != nil {
                registerWaitSentinel(sentinel)
            }
            session.openURL(
                fileURL,
                overrideKind: request.mode,
                waitSentinelPath: sentinel,
                inNewTab: true
            )
        }
    }

    public func registerWaitSentinel(_ path: String?) {
        guard let path, !path.isEmpty else { return }
        waitReferenceCounts[path, default: 0] += 1
    }

    public func releaseWaitSentinel(_ path: String?) {
        guard let path, !path.isEmpty else { return }
        let remaining = (waitReferenceCounts[path] ?? 1) - 1
        if remaining <= 0 {
            waitReferenceCounts.removeValue(forKey: path)
            CLIProtocol.signalWaitComplete(sentinelPath: path)
        } else {
            waitReferenceCounts[path] = remaining
        }
    }

    // MARK: - Open Panels

    public func presentOpenFilePanel(in targetSession: WindowSessionState? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Select Markdown, Mermaid, MultiMarkdown files, or a folder."
        panel.allowedContentTypes = supportedDocumentContentTypes()

        if panel.runModal() == .OK {
            let session = targetSession ?? targetWindowSession(newWindow: false)
            for url in panel.urls {
                session.openURL(url, inNewTab: true)
            }
        }
    }

    public func presentOpenFolderPanel(in targetSession: WindowSessionState? = nil) {
        let session = targetSession ?? activeWindowSession
        let hasExistingFolders = session?.hasWorkspaceFolders ?? false

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = hasExistingFolders ? "Add Folder" : "Open Folder"
        panel.message = "Choose one or more folders to browse Markdown & Mermaid documents."

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let resolvedSession = session ?? targetWindowSession(newWindow: false)
            resolvedSession.openFolderURLs(panel.urls)
        }
    }

    private func supportedDocumentContentTypes() -> [UTType] {
        var types: [UTType] = [.folder]
        for ext in WorkspaceNode.supportedExtensions {
            if let utType = UTType(filenameExtension: ext) {
                types.append(utType)
            }
        }
        return types
    }

    // MARK: - Render Options & Persistence

    public func updateRenderOptions(_ mutate: (inout RenderOptions) -> Void) {
        let previous = renderOptions
        mutate(&renderOptions)
        saveRenderOptions()

        let themeChanged = previous.themeId != renderOptions.themeId
            || previous.appearance != renderOptions.appearance
            || previous.glassIntensity != renderOptions.glassIntensity
            || previous.fontScale != renderOptions.fontScale
            || previous.bodyFont != renderOptions.bodyFont
            || previous.codeFont != renderOptions.codeFont
            || previous.contentWidth != renderOptions.contentWidth
            || previous.lineHeight != renderOptions.lineHeight
            || previous.customCSSPath != renderOptions.customCSSPath

        let contentSettingsChanged = previous.allowRemoteImages != renderOptions.allowRemoteImages
            || previous.enableMath != renderOptions.enableMath
            || previous.enableCallouts != renderOptions.enableCallouts
            || previous.enableFrontmatterCard != renderOptions.enableFrontmatterCard

        let liveReloadChanged = previous.liveReloadEnabled != renderOptions.liveReloadEnabled

        for session in windows {
            if contentSettingsChanged {
                session.rerenderAllTabs(preserveScroll: true)
            } else if themeChanged {
                session.applyThemeToAllTabs()
            }
            if liveReloadChanged {
                session.updateLiveReloadWatching()
            }
        }
    }

    // MARK: - Session & Reading Position Persistence

    public func readingPosition(for url: URL) -> Double? {
        readingPositions[url.standardizedFileURL.path]
    }

    public func recordReadingPosition(_ scrollY: Double, for source: DocumentSource) {
        guard case .file(let url) = source else { return }
        SessionPersistenceStore.recordReadingPosition(
            scrollY,
            for: url.standardizedFileURL.path,
            in: &readingPositions
        )
        scheduleSessionSave()
    }

    public func scheduleSessionSave() {
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveSessionNow()
        }
    }

    public func saveSessionNow() {
        sessionSaveTask?.cancel()
        let savedWindows: [SavedWindowState] = windows.compactMap { session in
            let savedTabs: [SavedTabState] = session.tabs.compactMap { tab in
                guard case .file(let url) = tab.document.source else { return nil }
                return SavedTabState(
                    filePath: url.standardizedFileURL.path,
                    overrideKind: tab.document.overrideKind
                )
            }
            guard !savedTabs.isEmpty || !session.workspaceRoots.isEmpty else { return nil }
            let activeIdx = session.tabs.firstIndex(where: { $0.id == session.activeTabID }) ?? 0
            return SavedWindowState(
                tabs: savedTabs,
                activeTabIndex: max(0, min(activeIdx, max(0, savedTabs.count - 1))),
                workspaceRootPaths: session.workspaceRoots.map { $0.url.standardizedFileURL.path },
                isSidebarVisible: session.isSidebarVisible,
                sidebarModeRawValue: session.sidebarMode.rawValue
            )
        }
        sessionStore.save(SavedSessionSnapshot(windows: savedWindows, readingPositions: readingPositions))
    }

    @discardableResult
    public func restorePreviousSessionIfAvailable() -> Bool {
        guard let snapshot = sessionStore.load(), !snapshot.windows.isEmpty else {
            return false
        }
        readingPositions = snapshot.readingPositions
        var restoredAny = false
        let fm = FileManager.default

        for savedWin in snapshot.windows {
            let validTabs = savedWin.tabs.filter { fm.fileExists(atPath: $0.filePath) }
            let validWorkspaceURLs: [URL] = savedWin.workspaceRootPaths.compactMap { rootPath in
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue {
                    return URL(fileURLWithPath: rootPath).standardizedFileURL
                }
                return nil
            }

            guard !validTabs.isEmpty || !validWorkspaceURLs.isEmpty else { continue }
            restoredAny = true

            let session = openManagedWindow()
            if !validWorkspaceURLs.isEmpty {
                session.workspaceRoots = validWorkspaceURLs.map { WorkspaceNode.scanDirectory($0) }
            }
            for tab in validTabs {
                session.openFileURL(
                    URL(fileURLWithPath: tab.filePath),
                    overrideKind: tab.overrideKind,
                    inNewTab: true
                )
            }
            if session.tabs.indices.contains(savedWin.activeTabIndex) {
                session.selectTab(session.tabs[savedWin.activeTabIndex].id)
            }
            session.isSidebarVisible = savedWin.isSidebarVisible
            if let mode = SidebarMode(rawValue: savedWin.sidebarModeRawValue) {
                session.sidebarMode = mode
            }
        }
        return restoredAny
    }

    public func zoomIn() {
        updateRenderOptions { $0.fontScale = min(2.0, (($0.fontScale + 0.1) * 100).rounded() / 100) }
    }

    public func zoomOut() {
        updateRenderOptions { $0.fontScale = max(0.7, (($0.fontScale - 0.1) * 100).rounded() / 100) }
    }

    public func resetZoom() {
        updateRenderOptions { $0.fontScale = 1.0 }
    }

    private func observeSystemAppearance() {
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.renderOptions.appearance == .system else { return }
                for session in self.windows {
                    session.applyThemeToAllTabs()
                }
            }
        }
    }

    private static func loadRenderOptions() -> RenderOptions {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.renderOptions),
              let decoded = try? JSONDecoder().decode(RenderOptions.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveRenderOptions() {
        if let data = try? JSONEncoder().encode(renderOptions) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.renderOptions)
        }
    }

    // MARK: - Recent Files

    public func addRecentURL(_ url: URL) {
        let standardized = url.standardizedFileURL
        recentURLs.removeAll { $0.standardizedFileURL == standardized }
        recentURLs.insert(standardized, at: 0)
        if recentURLs.count > 12 {
            recentURLs = Array(recentURLs.prefix(12))
        }
        saveRecentURLs()
    }

    public func clearRecentURLs() {
        recentURLs.removeAll()
        saveRecentURLs()
    }

    private static func loadRecentURLs() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: DefaultsKey.recentPaths) ?? []
        return paths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path).standardizedFileURL
        }
    }

    private func saveRecentURLs() {
        UserDefaults.standard.set(recentURLs.map(\.path), forKey: DefaultsKey.recentPaths)
    }

    // MARK: - CLI Installation

    public func refreshCLIStatus() {
        cliInstallStatus = CLIInstaller.status()
    }

    public func installCLITool() {
        do {
            let installedPath = try CLIInstaller.install()
            refreshCLIStatus()
            let inPATH = CLIInstaller.isDestinationInPATH(installedPath)
            if inPATH {
                cliActionFeedback = "Installed at \(installedPath)"
            } else {
                cliActionFeedback = "Installed at \(installedPath). Add ~/.local/bin to your PATH."
            }
        } catch {
            cliActionFeedback = error.localizedDescription
            refreshCLIStatus()
        }
    }

    public func uninstallCLITool() {
        do {
            try CLIInstaller.uninstall()
            refreshCLIStatus()
            cliActionFeedback = "Removed symlink from \(CLIInstaller.defaultInstallPath)"
        } catch {
            cliActionFeedback = error.localizedDescription
            refreshCLIStatus()
        }
    }
}

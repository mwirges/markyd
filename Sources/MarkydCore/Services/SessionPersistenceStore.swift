import Foundation

public struct SavedTabState: Codable, Equatable, Sendable {
    public let filePath: String
    public let overrideKind: DocumentKind?

    public init(filePath: String, overrideKind: DocumentKind? = nil) {
        self.filePath = filePath
        self.overrideKind = overrideKind
    }
}

public struct SavedWindowState: Codable, Equatable, Sendable {
    public let tabs: [SavedTabState]
    public let activeTabIndex: Int
    public let workspaceRootPath: String?
    public let isSidebarVisible: Bool
    public let sidebarModeRawValue: String

    public init(
        tabs: [SavedTabState],
        activeTabIndex: Int,
        workspaceRootPath: String? = nil,
        isSidebarVisible: Bool = false,
        sidebarModeRawValue: String = "outline"
    ) {
        self.tabs = tabs
        self.activeTabIndex = activeTabIndex
        self.workspaceRootPath = workspaceRootPath
        self.isSidebarVisible = isSidebarVisible
        self.sidebarModeRawValue = sidebarModeRawValue
    }
}

public struct SavedSessionSnapshot: Codable, Equatable, Sendable {
    public let windows: [SavedWindowState]
    public let readingPositions: [String: Double]

    public init(windows: [SavedWindowState], readingPositions: [String: Double] = [:]) {
        self.windows = windows
        self.readingPositions = readingPositions
    }
}

public struct SessionPersistenceStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = SessionPersistenceStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Markyd", isDirectory: true)
            .appendingPathComponent("session.json", isDirectory: false)
    }

    public func load() -> SavedSessionSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(SavedSessionSnapshot.self, from: data)
    }

    public func save(_ snapshot: SavedSessionSnapshot) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    public static func recordReadingPosition(
        _ scrollY: Double,
        for path: String,
        in positions: inout [String: Double],
        maxEntries: Int = 200
    ) {
        guard scrollY.isFinite else { return }
        let clamped = max(0, scrollY)
        if clamped < 4 {
            positions.removeValue(forKey: path)
            return
        }
        positions[path] = clamped
        if positions.count > maxEntries {
            let overflow = positions.count - maxEntries
            for key in positions.keys.sorted().prefix(overflow) where key != path {
                positions.removeValue(forKey: key)
            }
        }
    }
}

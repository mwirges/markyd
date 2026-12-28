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
    public let workspaceRootPaths: [String]
    public let isSidebarVisible: Bool
    public let sidebarModeRawValue: String

    public var workspaceRootPath: String? {
        workspaceRootPaths.first
    }

    private enum CodingKeys: String, CodingKey {
        case tabs
        case activeTabIndex
        case workspaceRootPaths
        case workspaceRootPath
        case isSidebarVisible
        case sidebarModeRawValue
    }

    public init(
        tabs: [SavedTabState],
        activeTabIndex: Int,
        workspaceRootPaths: [String] = [],
        isSidebarVisible: Bool = false,
        sidebarModeRawValue: String = "outline"
    ) {
        self.tabs = tabs
        self.activeTabIndex = activeTabIndex
        self.workspaceRootPaths = workspaceRootPaths
        self.isSidebarVisible = isSidebarVisible
        self.sidebarModeRawValue = sidebarModeRawValue
    }

    public init(
        tabs: [SavedTabState],
        activeTabIndex: Int,
        workspaceRootPath: String?,
        isSidebarVisible: Bool = false,
        sidebarModeRawValue: String = "outline"
    ) {
        self.init(
            tabs: tabs,
            activeTabIndex: activeTabIndex,
            workspaceRootPaths: workspaceRootPath.map { [$0] } ?? [],
            isSidebarVisible: isSidebarVisible,
            sidebarModeRawValue: sidebarModeRawValue
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tabs = try container.decode([SavedTabState].self, forKey: .tabs)
        self.activeTabIndex = try container.decode(Int.self, forKey: .activeTabIndex)
        if let paths = try container.decodeIfPresent([String].self, forKey: .workspaceRootPaths) {
            self.workspaceRootPaths = paths
        } else if let legacyPath = try container.decodeIfPresent(String.self, forKey: .workspaceRootPath) {
            self.workspaceRootPaths = [legacyPath]
        } else {
            self.workspaceRootPaths = []
        }
        self.isSidebarVisible = try container.decodeIfPresent(Bool.self, forKey: .isSidebarVisible) ?? false
        self.sidebarModeRawValue = try container.decodeIfPresent(String.self, forKey: .sidebarModeRawValue) ?? "outline"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tabs, forKey: .tabs)
        try container.encode(activeTabIndex, forKey: .activeTabIndex)
        try container.encode(workspaceRootPaths, forKey: .workspaceRootPaths)
        try container.encode(isSidebarVisible, forKey: .isSidebarVisible)
        try container.encode(sidebarModeRawValue, forKey: .sidebarModeRawValue)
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

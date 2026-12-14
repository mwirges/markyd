import Foundation

public struct WorkspaceNode: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let children: [WorkspaceNode]?

    public static let supportedExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdtext", "mmd", "csv", "tsv"
    ]

    public static let skippedDirectoryNames: Set<String> = [
        ".git", "node_modules", ".build", ".DerivedData", "DerivedData"
    ]

    public init(url: URL, name: String, isDirectory: Bool, children: [WorkspaceNode]?) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.children = children
    }

    public static func scanDirectory(_ url: URL, maxDepth: Int = 6) -> WorkspaceNode {
        let rootURL = url.standardizedFileURL
        let children = scanChildren(of: rootURL, currentDepth: 0, maxDepth: maxDepth)
        let displayName = rootURL.lastPathComponent.isEmpty ? rootURL.path : rootURL.lastPathComponent
        return WorkspaceNode(
            url: rootURL,
            name: displayName,
            isDirectory: true,
            children: children
        )
    }

    private static func scanChildren(of directoryURL: URL, currentDepth: Int, maxDepth: Int) -> [WorkspaceNode] {
        guard currentDepth < maxDepth else { return [] }

        let fileManager = FileManager.default
        let resourceKeys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .nameKey]

        guard let entries = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var directories: [WorkspaceNode] = []
        var files: [WorkspaceNode] = []

        for entry in entries {
            let name = entry.lastPathComponent
            if name.hasPrefix(".") || skippedDirectoryNames.contains(name) {
                continue
            }

            guard let values = try? entry.resourceValues(forKeys: Set(resourceKeys)) else {
                continue
            }

            if values.isSymbolicLink == true {
                continue
            }

            if values.isDirectory == true {
                let subChildren = scanChildren(of: entry, currentDepth: currentDepth + 1, maxDepth: maxDepth)
                if !subChildren.isEmpty {
                    directories.append(
                        WorkspaceNode(
                            url: entry.standardizedFileURL,
                            name: name,
                            isDirectory: true,
                            children: subChildren
                        )
                    )
                }
            } else if values.isRegularFile == true {
                let ext = entry.pathExtension.lowercased()
                if supportedExtensions.contains(ext) {
                    files.append(
                        WorkspaceNode(
                            url: entry.standardizedFileURL,
                            name: name,
                            isDirectory: false,
                            children: nil
                        )
                    )
                }
            }
        }

        directories.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return directories + files
    }
}

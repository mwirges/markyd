import Foundation

public protocol WikilinkResolver: Sendable {
    func resolve(target: String, relativeTo currentDocumentURL: URL?, workspaceRoot: URL?) -> URL?
    func resolve(target: String, relativeTo currentDocumentURL: URL?, workspaceRoots: [URL]) -> URL?
}

public extension WikilinkResolver {
    func resolve(target: String, relativeTo currentDocumentURL: URL?, workspaceRoots: [URL]) -> URL? {
        if workspaceRoots.isEmpty {
            return resolve(target: target, relativeTo: currentDocumentURL, workspaceRoot: nil)
        }
        for root in workspaceRoots {
            if let resolved = resolve(target: target, relativeTo: currentDocumentURL, workspaceRoot: root) {
                return resolved
            }
        }
        return nil
    }
}

public struct DefaultWorkspaceWikilinkResolver: WikilinkResolver, Sendable {
    public init() {}

    public func resolve(target: String, relativeTo currentDocumentURL: URL?, workspaceRoot: URL?) -> URL? {
        resolve(
            target: target,
            relativeTo: currentDocumentURL,
            workspaceRoots: workspaceRoot.map { [$0] } ?? []
        )
    }

    public func resolve(target: String, relativeTo currentDocumentURL: URL?, workspaceRoots: [URL]) -> URL? {
        let cleaned = normalizeTarget(target)
        guard !cleaned.isEmpty else { return nil }

        let candidateNames = candidateFilenames(for: cleaned)
        let fm = FileManager.default

        if let baseDir = currentDocumentURL?.deletingLastPathComponent() {
            for candidate in candidateNames {
                let candidateURL = baseDir.appendingPathComponent(candidate).standardizedFileURL
                if fm.fileExists(atPath: candidateURL.path) {
                    return candidateURL
                }
            }
        }

        for workspaceRoot in workspaceRoots {
            for candidate in candidateNames {
                let directURL = workspaceRoot.appendingPathComponent(candidate).standardizedFileURL
                if fm.fileExists(atPath: directURL.path) {
                    return directURL
                }
            }

            let rootNode = WorkspaceNode.scanDirectory(workspaceRoot)
            if let matched = searchTree(node: rootNode, candidates: candidateNames) {
                return matched
            }
        }

        return nil
    }

    private func normalizeTarget(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[[") && cleaned.hasSuffix("]]") && cleaned.count >= 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2))
        }
        if let pipeIndex = cleaned.firstIndex(of: "|") {
            cleaned = String(cleaned[..<pipeIndex])
        }
        if let hashIndex = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIndex])
        }
        return String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractFragment(from raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[[") && cleaned.hasSuffix("]]") && cleaned.count >= 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2))
        }
        if let pipeIndex = cleaned.firstIndex(of: "|") {
            cleaned = String(cleaned[..<pipeIndex])
        }
        guard let hashIndex = cleaned.firstIndex(of: "#") else {
            return nil
        }
        let rawFragment = String(cleaned[cleaned.index(after: hashIndex)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawFragment.isEmpty else { return nil }
        return rawFragment.removingPercentEncoding ?? rawFragment
    }

    private func candidateFilenames(for cleaned: String) -> [String] {
        let ext = (cleaned as NSString).pathExtension.lowercased()
        if !ext.isEmpty && WorkspaceNode.supportedExtensions.contains(ext) {
            return [cleaned]
        }
        return [
            cleaned,
            "\(cleaned).md",
            "\(cleaned).markdown",
            "\(cleaned).mmd"
        ]
    }

    private func searchTree(node: WorkspaceNode, candidates: [String]) -> URL? {
        let candidateSet = Set(candidates.map { $0.lowercased() })

        func dfs(_ current: WorkspaceNode) -> URL? {
            if !current.isDirectory {
                let fileName = current.name.lowercased()
                let stem = current.url.deletingPathExtension().lastPathComponent.lowercased()
                if candidateSet.contains(fileName) || candidateSet.contains(stem) {
                    return current.url
                }
                return nil
            }
            for child in current.children ?? [] {
                if let hit = dfs(child) {
                    return hit
                }
            }
            return nil
        }

        return dfs(node)
    }
}

import Foundation

public struct WorkspaceSearchMatch: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileURL: URL
    public let relativePath: String
    public let lineNumber: Int
    public let lineText: String
    public let matchColumn: Int
    public let matchLength: Int

    public init(
        fileURL: URL,
        relativePath: String,
        lineNumber: Int,
        lineText: String,
        matchColumn: Int,
        matchLength: Int
    ) {
        self.id = "\(fileURL.path):\(lineNumber):\(matchColumn)"
        self.fileURL = fileURL
        self.relativePath = relativePath
        self.lineNumber = lineNumber
        self.lineText = lineText
        self.matchColumn = matchColumn
        self.matchLength = matchLength
    }
}

public enum WorkspaceSearchService {
    private static let maxFileBytes = 5 * 1024 * 1024

    public static func searchAsync(
        query: String,
        in rootURL: URL,
        maxResults: Int = 200
    ) async -> [WorkspaceSearchMatch] {
        await Task.detached(priority: .userInitiated) {
            search(query: query, in: rootURL, maxResults: maxResults)
        }.value
    }

    public static func search(
        query: String,
        in rootURL: URL,
        maxResults: Int = 200
    ) -> [WorkspaceSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxResults > 0 else { return [] }

        let standardizedRoot = rootURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardizedRoot.path, isDirectory: &isDir),
              isDir.boolValue else {
            return []
        }

        let files = collectFiles(in: standardizedRoot)
        var results: [WorkspaceSearchMatch] = []
        results.reserveCapacity(min(maxResults, 64))

        for fileURL in files {
            if Task.isCancelled || results.count >= maxResults {
                break
            }

            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > maxFileBytes {
                continue
            }

            guard let data = try? Data(contentsOf: fileURL),
                  let content = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf16)
                    ?? String(data: data, encoding: .isoLatin1) else {
                continue
            }

            let relPath = relativePath(of: fileURL, to: standardizedRoot)
            let normalized = content
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.components(separatedBy: "\n")

            for (idx, line) in lines.enumerated() {
                if Task.isCancelled || results.count >= maxResults {
                    break
                }
                guard let range = line.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) else {
                    continue
                }
                let col = line.distance(from: line.startIndex, to: range.lowerBound)
                let length = line.distance(from: range.lowerBound, to: range.upperBound)
                let snippet = line.trimmingCharacters(in: .whitespaces)
                let displayLine = snippet.count > 220 ? String(snippet.prefix(220)) + "…" : line
                let leadingTrim = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                let adjustedCol = max(0, col - leadingTrim)
                let finalSnippet = displayLine.trimmingCharacters(in: .whitespaces)
                let safeCol = min(adjustedCol, finalSnippet.count)
                let safeLen = min(length, max(0, finalSnippet.count - safeCol))

                results.append(
                    WorkspaceSearchMatch(
                        fileURL: fileURL,
                        relativePath: relPath,
                        lineNumber: idx + 1,
                        lineText: finalSnippet,
                        matchColumn: safeCol,
                        matchLength: safeLen
                    )
                )
            }
        }

        return results
    }

    private static func collectFiles(in rootURL: URL, maxDepth: Int = 8) -> [URL] {
        var collected: [URL] = []

        func walk(_ dirURL: URL, depth: Int) {
            guard depth < maxDepth, !Task.isCancelled else { return }
            let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            ) else {
                return
            }

            let sorted = entries.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }

            for entry in sorted {
                let name = entry.lastPathComponent
                if name.hasPrefix(".") || WorkspaceNode.skippedDirectoryNames.contains(name) {
                    continue
                }
                guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                      values.isSymbolicLink != true else {
                    continue
                }
                if values.isDirectory == true {
                    walk(entry.standardizedFileURL, depth: depth + 1)
                } else if values.isRegularFile == true {
                    let ext = entry.pathExtension.lowercased()
                    if WorkspaceNode.supportedExtensions.contains(ext) {
                        collected.append(entry.standardizedFileURL)
                    }
                }
            }
        }

        walk(rootURL, depth: 0)
        return collected
    }

    private static func relativePath(of fileURL: URL, to rootURL: URL) -> String {
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        if fileURL.path.hasPrefix(rootPath) {
            return String(fileURL.path.dropFirst(rootPath.count))
        }
        return fileURL.lastPathComponent
    }
}

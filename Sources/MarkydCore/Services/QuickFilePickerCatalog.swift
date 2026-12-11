import Foundation

public struct QuickPickerEntry: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let relativePath: String
    public let isDirectory: Bool
    public let childDocumentCount: Int?
    public let documentKind: DocumentKind?

    public init(
        url: URL,
        name: String,
        relativePath: String,
        isDirectory: Bool,
        childDocumentCount: Int? = nil,
        documentKind: DocumentKind? = nil
    ) {
        self.url = url
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.childDocumentCount = childDocumentCount
        self.documentKind = documentKind
    }
}

public enum QuickFilePickerCatalog {
    public static let maxSearchDepth = 6
    private static let maxDirectoryCountEntries = 250

    public static func parentDirectory(of directoryURL: URL) -> URL? {
        let standardized = directoryURL.standardizedFileURL
        guard standardized.path != "/" else { return nil }
        return standardized.deletingLastPathComponent()
    }

    public static func listDirectory(_ directoryURL: URL, query: String = "") -> [QuickPickerEntry] {
        let rootURL = directoryURL.standardizedFileURL
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedQuery.isEmpty {
            return listImmediateEntries(in: rootURL)
        }

        return searchEntries(in: rootURL, query: trimmedQuery)
    }

    // MARK: - Immediate Directory Listing

    private static func listImmediateEntries(in directoryURL: URL) -> [QuickPickerEntry] {
        let entries = immediateDirectoryContents(of: directoryURL)
        var directories: [QuickPickerEntry] = []
        var files: [QuickPickerEntry] = []

        for entry in entries {
            let name = entry.url.lastPathComponent
            if entry.isDirectory {
                let count = boundedDocumentCount(in: entry.url)
                directories.append(
                    QuickPickerEntry(
                        url: entry.url,
                        name: name,
                        relativePath: name,
                        isDirectory: true,
                        childDocumentCount: count,
                        documentKind: nil
                    )
                )
            } else if isSupportedFile(entry.url) {
                files.append(
                    QuickPickerEntry(
                        url: entry.url,
                        name: name,
                        relativePath: name,
                        isDirectory: false,
                        childDocumentCount: nil,
                        documentKind: inferDocumentKind(for: entry.url)
                    )
                )
            }
        }

        directories.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return directories + files
    }

    // MARK: - Recursive Filtered Search

    private static func searchEntries(in rootURL: URL, query: String) -> [QuickPickerEntry] {
        var candidates: [QuickPickerEntry] = []

        // Include immediate subdirectories in query results.
        for entry in immediateDirectoryContents(of: rootURL) where entry.isDirectory {
            let name = entry.url.lastPathComponent
            candidates.append(
                QuickPickerEntry(
                    url: entry.url,
                    name: name,
                    relativePath: name,
                    isDirectory: true,
                    childDocumentCount: boundedDocumentCount(in: entry.url),
                    documentKind: nil
                )
            )
        }

        // Recursively collect supported files up to maxSearchDepth.
        collectSupportedFiles(
            in: rootURL,
            relativePrefix: "",
            depth: 0,
            into: &candidates
        )

        var scored: [(entry: QuickPickerEntry, score: Int)] = []
        scored.reserveCapacity(candidates.count)

        for entry in candidates {
            if let score = matchScore(query: query, name: entry.name, relativePath: entry.relativePath) {
                scored.append((entry, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.entry.relativePath.localizedStandardCompare(rhs.entry.relativePath) == .orderedAscending
        }

        return scored.map(\.entry)
    }

    private static func collectSupportedFiles(
        in directoryURL: URL,
        relativePrefix: String,
        depth: Int,
        into results: inout [QuickPickerEntry]
    ) {
        guard depth < maxSearchDepth else { return }

        for item in immediateDirectoryContents(of: directoryURL) {
            let name = item.url.lastPathComponent
            let relPath = relativePrefix.isEmpty ? name : "\(relativePrefix)/\(name)"

            if item.isDirectory {
                collectSupportedFiles(
                    in: item.url,
                    relativePrefix: relPath,
                    depth: depth + 1,
                    into: &results
                )
            } else if isSupportedFile(item.url) {
                results.append(
                    QuickPickerEntry(
                        url: item.url,
                        name: name,
                        relativePath: relPath,
                        isDirectory: false,
                        childDocumentCount: nil,
                        documentKind: inferDocumentKind(for: item.url)
                    )
                )
            }
        }
    }

    // MARK: - Scoring

    private static func matchScore(query: String, name: String, relativePath: String) -> Int? {
        let q = query.lowercased()
        let nameLower = name.lowercased()
        let pathLower = relativePath.lowercased()

        // Tier 1: Exact match & exact prefix
        if nameLower == q {
            return 1000
        }
        if nameLower.hasPrefix(q) {
            return 880 - min(name.count, 80)
        }
        if pathLower.hasPrefix(q) {
            return 820 - min(relativePath.count, 80)
        }

        // Tier 2: Word-boundary / substring match
        if let range = nameLower.range(of: q) {
            if isWordBoundary(at: range.lowerBound, in: nameLower) {
                return 720 - min(name.count, 80)
            }
            return 620 - min(name.count, 80)
        }
        if let range = pathLower.range(of: q) {
            if isWordBoundary(at: range.lowerBound, in: pathLower) {
                return 540 - min(relativePath.count, 80)
            }
            return 480 - min(relativePath.count, 80)
        }

        // Tier 3: Fuzzy subsequence match
        if let nameFuzzy = fuzzySubsequenceScore(query: q, target: nameLower) {
            return 300 + nameFuzzy
        }
        if let pathFuzzy = fuzzySubsequenceScore(query: q, target: pathLower) {
            return 150 + pathFuzzy
        }

        return nil
    }

    private static func isWordBoundary(at index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        let prev = text[text.index(before: index)]
        return !prev.isLetter && !prev.isNumber
    }

    private static func fuzzySubsequenceScore(query: String, target: String) -> Int? {
        let qChars = Array(query)
        let tChars = Array(target)
        guard !qChars.isEmpty, qChars.count <= tChars.count else { return nil }

        var qIdx = 0
        var lastMatchIdx: Int?
        var bonus = 0

        for (tIdx, tChar) in tChars.enumerated() {
            if tChar == qChars[qIdx] {
                if let prev = lastMatchIdx, prev + 1 == tIdx {
                    bonus += 12
                }
                if tIdx == 0 || (!tChars[tIdx - 1].isLetter && !tChars[tIdx - 1].isNumber) {
                    bonus += 8
                }
                lastMatchIdx = tIdx
                qIdx += 1
                if qIdx == qChars.count {
                    return max(0, bonus - max(0, tChars.count - qChars.count) / 4)
                }
            }
        }

        return nil
    }

    // MARK: - Filesystem Helpers

    private struct DirectoryItem {
        let url: URL
        let isDirectory: Bool
    }

    private static func immediateDirectoryContents(of directoryURL: URL) -> [DirectoryItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]

        guard let contents = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [DirectoryItem] = []
        items.reserveCapacity(contents.count)

        for url in contents {
            let name = url.lastPathComponent
            if name.hasPrefix(".") || WorkspaceNode.skippedDirectoryNames.contains(name) {
                continue
            }

            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else {
                continue
            }

            if values.isDirectory == true {
                items.append(DirectoryItem(url: url.standardizedFileURL, isDirectory: true))
            } else if values.isRegularFile == true {
                items.append(DirectoryItem(url: url.standardizedFileURL, isDirectory: false))
            }
        }

        return items
    }

    private static func isSupportedFile(_ url: URL) -> Bool {
        WorkspaceNode.supportedExtensions.contains(url.pathExtension.lowercased())
    }

    private static func inferDocumentKind(for url: URL) -> DocumentKind {
        let ext = url.pathExtension.lowercased()
        if ext == "mmd" {
            if let snippet = readHeadSnippet(of: url, maxBytes: 4096) {
                return DocumentKind.detect(url: url, content: snippet)
            }
            return .multiMarkdown
        }
        return DocumentKind.detect(url: url, content: "")
    }

    private static func readHeadSnippet(of url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else {
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func boundedDocumentCount(in directoryURL: URL) -> Int? {
        var visited = 0
        var docCount = 0

        func walk(_ dir: URL, depth: Int) {
            guard depth < 2, visited < maxDirectoryCountEntries else { return }
            for item in immediateDirectoryContents(of: dir) {
                visited += 1
                if visited > maxDirectoryCountEntries { return }
                if item.isDirectory {
                    walk(item.url, depth: depth + 1)
                } else if isSupportedFile(item.url) {
                    docCount += 1
                }
            }
        }

        walk(directoryURL, depth: 0)
        return docCount
    }
}

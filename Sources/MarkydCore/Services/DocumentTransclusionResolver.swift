import Foundation

public enum DocumentTransclusionResolver {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "heic", "avif"
    ]

    public static func expand(
        content: String,
        documentURL: URL?,
        workspaceRoot: URL?,
        wikilinkResolver: any WikilinkResolver = DefaultWorkspaceWikilinkResolver(),
        maxDepth: Int = 4
    ) -> String {
        expand(
            content: content,
            documentURL: documentURL,
            workspaceRoots: workspaceRoot.map { [$0] } ?? [],
            wikilinkResolver: wikilinkResolver,
            maxDepth: maxDepth
        )
    }

    public static func expand(
        content: String,
        documentURL: URL?,
        workspaceRoots: [URL],
        wikilinkResolver: any WikilinkResolver = DefaultWorkspaceWikilinkResolver(),
        maxDepth: Int = 4
    ) -> String {
        var visited: Set<URL> = []
        if let documentURL {
            visited.insert(documentURL.standardizedFileURL)
        }
        return expandRecursive(
            content: content,
            documentURL: documentURL,
            workspaceRoots: workspaceRoots,
            wikilinkResolver: wikilinkResolver,
            visited: &visited,
            depth: 0,
            maxDepth: maxDepth
        )
    }

    private static func expandRecursive(
        content: String,
        documentURL: URL?,
        workspaceRoots: [URL],
        wikilinkResolver: any WikilinkResolver,
        visited: inout Set<URL>,
        depth: Int,
        maxDepth: Int
    ) -> String {
        guard depth < maxDepth else { return content }

        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)

        var activeFenceChar: Character?
        var activeFenceCount = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = parseFencePrefix(trimmed) {
                if let current = activeFenceChar {
                    if fence.char == current && fence.count >= activeFenceCount {
                        activeFenceChar = nil
                        activeFenceCount = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                }
                outputLines.append(line)
                continue
            }

            if activeFenceChar != nil {
                outputLines.append(line)
                continue
            }

            let expandedLine = expandTokensInLine(
                line,
                documentURL: documentURL,
                workspaceRoots: workspaceRoots,
                wikilinkResolver: wikilinkResolver,
                visited: &visited,
                depth: depth,
                maxDepth: maxDepth
            )
            outputLines.append(expandedLine)
        }

        return outputLines.joined(separator: "\n")
    }

    private static func expandTokensInLine(
        _ line: String,
        documentURL: URL?,
        workspaceRoots: [URL],
        wikilinkResolver: any WikilinkResolver,
        visited: inout Set<URL>,
        depth: Int,
        maxDepth: Int
    ) -> String {
        var result = ""
        var idx = line.startIndex
        var inInlineCode = false
        var inlineFenceLen = 0

        while idx < line.endIndex {
            if line[idx] == "`" {
                var runEnd = idx
                while runEnd < line.endIndex && line[runEnd] == "`" {
                    runEnd = line.index(after: runEnd)
                }
                let count = line.distance(from: idx, to: runEnd)
                if !inInlineCode {
                    inInlineCode = true
                    inlineFenceLen = count
                } else if count == inlineFenceLen {
                    inInlineCode = false
                    inlineFenceLen = 0
                }
                result.append(contentsOf: line[idx..<runEnd])
                idx = runEnd
                continue
            }

            if !inInlineCode {
                // 1. Obsidian embed ![[...]]
                if line[idx...].hasPrefix("![["),
                   let closeRange = line.range(of: "]]", range: line.index(idx, offsetBy: 3)..<line.endIndex) {
                    let rawInner = String(line[line.index(idx, offsetBy: 3)..<closeRange.lowerBound])
                    let replacement = resolveObsidianEmbed(
                        rawInner: rawInner,
                        documentURL: documentURL,
                        workspaceRoots: workspaceRoots,
                        wikilinkResolver: wikilinkResolver,
                        visited: &visited,
                        depth: depth,
                        maxDepth: maxDepth
                    )
                    result.append(replacement)
                    idx = closeRange.upperBound
                    continue
                }

                // 2. MultiMarkdown transclusion {{path/to/file.md}}
                if line[idx...].hasPrefix("{{"),
                   let closeRange = line.range(of: "}}", range: line.index(idx, offsetBy: 2)..<line.endIndex) {
                    let rawInner = String(line[line.index(idx, offsetBy: 2)..<closeRange.lowerBound])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rawInner.isEmpty,
                       !rawInner.contains("{"),
                       let replacement = resolveMMDTransclusion(
                           targetPath: rawInner,
                           documentURL: documentURL,
                           workspaceRoots: workspaceRoots,
                           wikilinkResolver: wikilinkResolver,
                           visited: &visited,
                           depth: depth,
                           maxDepth: maxDepth
                       ) {
                        result.append(replacement)
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            result.append(line[idx])
            idx = line.index(after: idx)
        }

        return result
    }

    private static func resolveObsidianEmbed(
        rawInner: String,
        documentURL: URL?,
        workspaceRoots: [URL],
        wikilinkResolver: any WikilinkResolver,
        visited: inout Set<URL>,
        depth: Int,
        maxDepth: Int
    ) -> String {
        let trimmed = rawInner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "![[\(rawInner)]]" }

        let parts = trimmed.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let targetWithFragment = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let modifier = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil

        let hashSplit = targetWithFragment.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let targetPath = hashSplit[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let fragment = hashSplit.count > 1 ? hashSplit[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil

        // Image embed
        let ext = (targetPath as NSString).pathExtension.lowercased()
        if imageExtensions.contains(ext),
           let resolvedImage = resolveAssetURL(targetPath, documentURL: documentURL, workspaceRoots: workspaceRoots) {
            let safePath = relativeOrFileReference(resolvedImage, relativeTo: documentURL)
            if let modifier, let width = Int(modifier), width > 0 {
                return "<img src=\"\(escapeAttr(safePath))\" alt=\"\(escapeAttr(resolvedImage.lastPathComponent))\" width=\"\(width)\">"
            }
            let alt = (modifier?.isEmpty == false) ? modifier! : resolvedImage.lastPathComponent
            return "![\(alt)](\(safePath))"
        }

        // Note embed
        guard let targetURL = wikilinkResolver.resolve(
            target: targetPath,
            relativeTo: documentURL,
            workspaceRoots: workspaceRoots
        ) else {
            return "![[\(rawInner)]]"
        }

        let standardized = targetURL.standardizedFileURL
        guard !visited.contains(standardized),
              let rawNote = try? String(contentsOf: standardized, encoding: .utf8) else {
            return "> [!WARNING] Transclusion skipped (cycle or unreadable): `\(targetPath)`"
        }

        visited.insert(standardized)
        defer { visited.remove(standardized) }

        var body = stripFrontmatter(rawNote)
        if let fragment, !fragment.isEmpty, let section = extractHeadingSection(named: fragment, from: body) {
            body = section
        }

        let expanded = expandRecursive(
            content: body,
            documentURL: standardized,
            workspaceRoots: workspaceRoots,
            wikilinkResolver: wikilinkResolver,
            visited: &visited,
            depth: depth + 1,
            maxDepth: maxDepth
        )

        let title = (fragment?.isEmpty == false) ? "\(standardized.deletingPathExtension().lastPathComponent) § \(fragment!)" : standardized.deletingPathExtension().lastPathComponent
        let quotedBody = expanded
            .components(separatedBy: "\n")
            .map { $0.isEmpty ? ">" : "> \($0)" }
            .joined(separator: "\n")
        return "> [!NOTE] \(title)\n\(quotedBody)"
    }

    private static func resolveMMDTransclusion(
        targetPath: String,
        documentURL: URL?,
        workspaceRoots: [URL],
        wikilinkResolver: any WikilinkResolver,
        visited: inout Set<URL>,
        depth: Int,
        maxDepth: Int
    ) -> String? {
        guard targetPath.contains(".") || targetPath.contains("/") else {
            return nil
        }
        guard let resolved = resolveAssetURL(targetPath, documentURL: documentURL, workspaceRoots: workspaceRoots) else {
            return nil
        }
        let standardized = resolved.standardizedFileURL
        guard !visited.contains(standardized),
              let rawText = try? String(contentsOf: standardized, encoding: .utf8) else {
            return nil
        }

        visited.insert(standardized)
        defer { visited.remove(standardized) }

        let body = stripFrontmatter(rawText)
        return expandRecursive(
            content: body,
            documentURL: standardized,
            workspaceRoots: workspaceRoots,
            wikilinkResolver: wikilinkResolver,
            visited: &visited,
            depth: depth + 1,
            maxDepth: maxDepth
        )
    }

    private static func resolveAssetURL(
        _ targetPath: String,
        documentURL: URL?,
        workspaceRoots: [URL]
    ) -> URL? {
        let fm = FileManager.default
        if let baseDir = documentURL?.deletingLastPathComponent() {
            let direct = baseDir.appendingPathComponent(targetPath).standardizedFileURL
            if fm.fileExists(atPath: direct.path) {
                return direct
            }
        }
        let fileName = (targetPath as NSString).lastPathComponent.lowercased()
        for workspaceRoot in workspaceRoots {
            let rootDirect = workspaceRoot.appendingPathComponent(targetPath).standardizedFileURL
            if fm.fileExists(atPath: rootDirect.path) {
                return rootDirect
            }
            let tree = WorkspaceNode.scanDirectory(workspaceRoot)
            if let hit = findFileByName(fileName, in: tree) {
                return hit
            }
        }
        return nil
    }

    private static func findFileByName(_ lowerName: String, in node: WorkspaceNode) -> URL? {
        if !node.isDirectory {
            return node.name.lowercased() == lowerName ? node.url : nil
        }
        for child in node.children ?? [] {
            if let hit = findFileByName(lowerName, in: child) {
                return hit
            }
        }
        return nil
    }

    private static func relativeOrFileReference(_ target: URL, relativeTo source: URL?) -> String {
        guard let baseDir = source?.deletingLastPathComponent().standardizedFileURL else {
            return target.path
        }
        let baseComponents = baseDir.pathComponents
        let targetComponents = target.standardizedFileURL.pathComponents
        var common = 0
        while common < baseComponents.count &&
              common < targetComponents.count &&
              baseComponents[common] == targetComponents[common] {
            common += 1
        }
        guard common > 1 else {
            return target.path
        }
        let upCount = baseComponents.count - common
        let relParts = Array(repeating: "..", count: upCount) + Array(targetComponents[common...])
        return relParts.joined(separator: "/")
    }

    private static func stripFrontmatter(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), first == "---" else {
            return normalized
        }
        for i in 1..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return lines[(i + 1)...].joined(separator: "\n")
            }
        }
        return normalized
    }

    private static func extractHeadingSection(named heading: String, from markdown: String) -> String? {
        let targetSlug = slugify(heading)
        let lines = markdown.components(separatedBy: "\n")
        var captureStart: Int?
        var captureLevel = 7

        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#") else { continue }
            let level = trimmed.prefix(while: { $0 == "#" }).count
            guard level >= 1 && level <= 6 else { continue }
            let rest = trimmed.dropFirst(level)
            guard rest.first == " " || rest.first == "\t" else { continue }
            let title = rest.trimmingCharacters(in: .whitespaces)

            if let start = captureStart {
                if level <= captureLevel {
                    return lines[start..<i].joined(separator: "\n")
                }
            } else if title.caseInsensitiveCompare(heading) == .orderedSame || slugify(title) == targetSlug {
                captureStart = i
                captureLevel = level
            }
        }

        if let start = captureStart {
            return lines[start...].joined(separator: "\n")
        }
        return nil
    }

    private static func slugify(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var out = ""
        var prevDash = false
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if (CharacterSet.whitespaces.contains(scalar) || scalar == "-") && !prevDash && !out.isEmpty {
                out.append("-")
                prevDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out
    }

    private static func parseFencePrefix(_ trimmed: String) -> (char: Character, count: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        return (first, count)
    }

    private static func escapeAttr(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

import Foundation

public struct SlideDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let index: Int
    public let title: String
    public let markdown: String
    public let sourceStartLine: Int
    public let notes: String?

    public init(
        id: String,
        index: Int,
        title: String,
        markdown: String,
        sourceStartLine: Int,
        notes: String? = nil
    ) {
        self.id = id
        self.index = index
        self.title = title
        self.markdown = markdown
        self.sourceStartLine = sourceStartLine
        self.notes = notes
    }
}

public struct SlideDeckDescriptor: Hashable, Codable, Sendable {
    public let title: String?
    public let slides: [SlideDescriptor]

    public init(title: String? = nil, slides: [SlideDescriptor]) {
        self.title = title
        self.slides = slides
    }
}

public enum SlideDeckParser {
    public static func parseSlides(from content: String) -> SlideDeckDescriptor {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var index = 0
        var deckTitle: String?

        // Skip optional YAML frontmatter block at start of document.
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first == "---" {
            var closeIdx: Int?
            for i in 1..<lines.count {
                let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if trimmed == "---" {
                    closeIdx = i
                    break
                }
                if trimmed.lowercased().hasPrefix("title:") {
                    let raw = String(trimmed.dropFirst("title:".count))
                        .trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if !raw.isEmpty {
                        deckTitle = raw
                    }
                }
            }
            if let closeIdx {
                index = closeIdx + 1
            }
        }

        let bodyStartIndex = index
        var slides: [SlideDescriptor] = []
        var currentLines: [String] = []
        var currentStartLine = index + 1
        var activeFenceChar: Character?
        var activeFenceCount = 0

        func flushSlide() {
            if let slide = makeSlide(
                from: currentLines,
                index: slides.count,
                startLine: currentStartLine
            ) {
                slides.append(slide)
            }
            currentLines = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let fenceMarker = parseFencePrefix(trimmed) {
                if let currentChar = activeFenceChar {
                    if fenceMarker.char == currentChar && fenceMarker.count >= activeFenceCount {
                        activeFenceChar = nil
                        activeFenceCount = 0
                    }
                } else {
                    activeFenceChar = fenceMarker.char
                    activeFenceCount = fenceMarker.count
                }
                currentLines.append(line)
                index += 1
                continue
            }

            if activeFenceChar == nil && trimmed == "---" {
                flushSlide()
                index += 1
                currentStartLine = index + 1
                continue
            }

            currentLines.append(line)
            index += 1
        }

        flushSlide()

        // Fallback: if the document has no `---` slide dividers, split on `#` / `##` headings
        // when at least two top/second-level headings exist outside code fences.
        if slides.count <= 1 {
            let bodyLines = Array(lines[bodyStartIndex...])
            let headingSections = splitOnMajorHeadings(bodyLines, baseLineOffset: bodyStartIndex)
            if headingSections.count >= 2 {
                var headingSlides: [SlideDescriptor] = []
                for section in headingSections {
                    if let slide = makeSlide(
                        from: section.lines,
                        index: headingSlides.count,
                        startLine: section.startLine
                    ) {
                        headingSlides.append(slide)
                    }
                }
                if headingSlides.count >= 2 {
                    slides = headingSlides
                }
            }
        }

        if deckTitle == nil {
            deckTitle = slides.first?.title
        }
        return SlideDeckDescriptor(title: deckTitle, slides: slides)
    }

    private static func makeSlide(
        from rawLines: [String],
        index: Int,
        startLine: Int
    ) -> SlideDescriptor? {
        let (cleanedLines, extractedNotes) = extractAndStripSpeakerNotes(from: rawLines)
        let rawMarkdown = cleanedLines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawMarkdown.isEmpty else {
            return nil
        }

        let extractedTitle = extractSlideTitle(from: cleanedLines) ?? "Slide \(index + 1)"
        return SlideDescriptor(
            id: "slide-\(index + 1)",
            index: index,
            title: extractedTitle,
            markdown: rawMarkdown,
            sourceStartLine: startLine,
            notes: extractedNotes
        )
    }

    private static func splitOnMajorHeadings(
        _ lines: [String],
        baseLineOffset: Int
    ) -> [(startLine: Int, lines: [String])] {
        var headingIndices: [Int] = []
        var activeFenceChar: Character?
        var activeFenceCount = 0

        for (offset, line) in lines.enumerated() {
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
                continue
            }
            guard activeFenceChar == nil else { continue }

            if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") {
                headingIndices.append(offset)
            }
        }

        guard headingIndices.count >= 2 else { return [] }

        var sections: [(startLine: Int, lines: [String])] = []
        for (idx, splitStart) in headingIndices.enumerated() {
            let sliceStart = idx == 0 ? 0 : splitStart
            let sliceEnd = (idx + 1 < headingIndices.count) ? headingIndices[idx + 1] : lines.count
            sections.append((
                startLine: baseLineOffset + sliceStart + 1,
                lines: Array(lines[sliceStart..<sliceEnd])
            ))
        }
        return sections
    }

    private static func parseFencePrefix(_ trimmed: String) -> (char: Character, count: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        return (first, count)
    }

    private static func extractSlideTitle(from lines: [String]) -> String? {
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    return title
                }
            }
        }
        return nil
    }

    private static func extractAndStripSpeakerNotes(from lines: [String]) -> (cleanedLines: [String], notes: String?) {
        var bodyLines = lines
        var noteParts: [String] = []

        // 1. Split off trailing `???` speaker notes section outside code fences.
        var activeFenceChar: Character?
        var activeFenceCount = 0
        for (idx, line) in lines.enumerated() {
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
                continue
            }
            if activeFenceChar == nil && trimmed == "???" {
                bodyLines = Array(lines[..<idx])
                let trailingNotes = lines[(idx + 1)...]
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !trailingNotes.isEmpty {
                    noteParts.append(trailingNotes)
                }
                break
            }
        }

        // 2. Strip inline/block `<!-- Note: ... -->` comments outside fenced code blocks.
        var cleanedBody = ""
        var fenceChar: Character?
        var fenceCount = 0
        var nonFenceChunk: [String] = []

        func flushNonFenceChunk() {
            guard !nonFenceChunk.isEmpty else { return }
            var chunk = nonFenceChunk.joined(separator: "\n")
            if let regex = try? NSRegularExpression(
                pattern: #"<!--\s*Note:\s*([\s\S]*?)-->"#,
                options: [.caseInsensitive]
            ) {
                let matches = regex.matches(in: chunk, range: NSRange(chunk.startIndex..<chunk.endIndex, in: chunk))
                for match in matches {
                    if let bodyRange = Range(match.range(at: 1), in: chunk) {
                        let noteText = String(chunk[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !noteText.isEmpty {
                            noteParts.append(noteText)
                        }
                    }
                }
                chunk = regex.stringByReplacingMatches(
                    in: chunk,
                    options: [],
                    range: NSRange(chunk.startIndex..<chunk.endIndex, in: chunk),
                    withTemplate: ""
                )
            }
            if !cleanedBody.isEmpty { cleanedBody += "\n" }
            cleanedBody += chunk
            nonFenceChunk.removeAll()
        }

        for line in bodyLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = parseFencePrefix(trimmed) {
                if let current = fenceChar {
                    if fence.char == current && fence.count >= fenceCount {
                        fenceChar = nil
                        fenceCount = 0
                    }
                    if !cleanedBody.isEmpty { cleanedBody += "\n" }
                    cleanedBody += line
                } else {
                    flushNonFenceChunk()
                    fenceChar = fence.char
                    fenceCount = fence.count
                    if !cleanedBody.isEmpty { cleanedBody += "\n" }
                    cleanedBody += line
                }
                continue
            }

            if fenceChar != nil {
                if !cleanedBody.isEmpty { cleanedBody += "\n" }
                cleanedBody += line
            } else {
                nonFenceChunk.append(line)
            }
        }
        flushNonFenceChunk()

        let combinedNotes = noteParts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        return (
            cleanedLines: cleanedBody.components(separatedBy: "\n"),
            notes: combinedNotes.isEmpty ? nil : combinedNotes
        )
    }
}

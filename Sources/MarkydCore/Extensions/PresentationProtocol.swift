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

        var slides: [SlideDescriptor] = []
        var currentLines: [String] = []
        var currentStartLine = index + 1
        var activeFenceChar: Character?
        var activeFenceCount = 0

        func flushSlide() {
            let rawMarkdown = currentLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawMarkdown.isEmpty else {
                currentLines = []
                return
            }

            let slideIdx = slides.count
            let extractedTitle = extractSlideTitle(from: currentLines) ?? "Slide \(slideIdx + 1)"
            let extractedNotes = extractSpeakerNotes(from: currentLines)
            slides.append(
                SlideDescriptor(
                    id: "slide-\(slideIdx + 1)",
                    index: slideIdx,
                    title: extractedTitle,
                    markdown: rawMarkdown,
                    sourceStartLine: currentStartLine,
                    notes: extractedNotes
                )
            )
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

        if deckTitle == nil {
            deckTitle = slides.first?.title
        }
        return SlideDeckDescriptor(title: deckTitle, slides: slides)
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

    private static func extractSpeakerNotes(from lines: [String]) -> String? {
        let joined = lines.joined(separator: "\n")
        if let start = joined.range(of: "<!-- Note:", options: .caseInsensitive),
           let end = joined[start.upperBound...].range(of: "-->") {
            let note = joined[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? nil : note
        }
        if let separatorIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "???" }) {
            let noteLines = lines[(separatorIdx + 1)...].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return noteLines.isEmpty ? nil : noteLines
        }
        return nil
    }
}

import Foundation

public enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case markdown
    case mermaid
    case multiMarkdown
    case tabular

    public var displayName: String {
        switch self {
        case .markdown:
            return "Markdown"
        case .mermaid:
            return "Mermaid"
        case .multiMarkdown:
            return "MultiMarkdown"
        case .tabular:
            return "CSV / TSV"
        }
    }

    public static let markdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdtext"
    ]

    public static let tabularExtensions: Set<String> = [
        "csv", "tsv"
    ]

    public static let mermaidHeaders: Set<String> = [
        "graph",
        "flowchart",
        "sequenceDiagram",
        "classDiagram",
        "stateDiagram",
        "stateDiagram-v2",
        "erDiagram",
        "gantt",
        "pie",
        "mindmap",
        "timeline",
        "gitGraph",
        "journey",
        "quadrantChart",
        "requirementDiagram",
        "C4Context",
        "C4Container",
        "C4Component",
        "C4Dynamic",
        "C4Deployment",
        "sankey-beta",
        "xychart-beta",
        "block-beta",
        "packet-beta",
        "kanban",
        "architecture-beta",
        "zenuml",
        "radar-beta"
    ]

    public static func detect(url: URL?, content: String) -> DocumentKind {
        let ext = url?.pathExtension.lowercased() ?? ""

        if markdownExtensions.contains(ext) {
            return .markdown
        }

        if tabularExtensions.contains(ext) {
            return .tabular
        }

        if ext == "mmd" {
            return startsWithMermaidDirective(content) ? .mermaid : .multiMarkdown
        }

        if url == nil || ext.isEmpty {
            return startsWithMermaidDirective(content) ? .mermaid : .markdown
        }

        return .markdown
    }

    public static func startsWithMermaidDirective(_ content: String) -> Bool {
        guard let directiveLine = firstSignificantDirectiveLine(in: content) else {
            return false
        }
        let token = extractLeadingToken(from: directiveLine)
        return mermaidHeaders.contains(token)
    }

    private static func firstSignificantDirectiveLine(in content: String) -> String? {
        var normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }

        let lines = normalized.components(separatedBy: "\n")
        var index = 0

        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Skip %%{ ... }%% Mermaid init/directive blocks and %% single-line comments.
            if trimmed.hasPrefix("%%{") {
                if trimmed.contains("}%%") {
                    index += 1
                    continue
                }
                index += 1
                while index < lines.count {
                    if lines[index].contains("}%%") {
                        index += 1
                        break
                    }
                    index += 1
                }
                continue
            }

            if trimmed.hasPrefix("%%") {
                index += 1
                continue
            }

            // Skip --- ... --- YAML frontmatter config blocks.
            if trimmed == "---" {
                var closeIndex: Int?
                var lookahead = index + 1
                while lookahead < lines.count {
                    if lines[lookahead].trimmingCharacters(in: .whitespaces) == "---" {
                        closeIndex = lookahead
                        break
                    }
                    lookahead += 1
                }
                if let end = closeIndex {
                    index = end + 1
                    continue
                }
                return trimmed
            }

            return trimmed
        }

        return nil
    }

    private static func extractLeadingToken(from line: String) -> String {
        let delimiters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":({[;"))
        var endIndex = line.startIndex
        while endIndex < line.endIndex {
            let scalar = line[endIndex].unicodeScalars.first!
            if delimiters.contains(scalar) {
                break
            }
            endIndex = line.index(after: endIndex)
        }
        return String(line[..<endIndex])
    }
}

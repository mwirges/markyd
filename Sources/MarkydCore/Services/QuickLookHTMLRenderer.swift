import Foundation

public enum QuickLookHTMLRenderer {
    public static func render(
        title: String,
        content: String,
        kind: DocumentKind,
        fileExtension: String = ""
    ) -> String {
        let body: String
        switch kind {
        case .mermaid:
            body = renderMermaidCard(content: content)
        case .tabular:
            let delimiter: Character = fileExtension.lowercased() == "tsv" ? "\t" : ","
            body = renderTabularHTML(content: content, delimiter: delimiter)
        case .markdown, .multiMarkdown:
            body = renderMarkdownHTML(content: content)
        }

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0">
          <meta name="color-scheme" content="light dark">
          <title>\(escapeHTML(title))</title>
          <style>
            :root {
              color-scheme: light dark;
              --bg: #ffffff;
              --fg: #171a21;
              --muted: #5b6475;
              --border: #d8dee9;
              --code-bg: #f3f5f9;
              --accent: #007aff;
            }
            @media (prefers-color-scheme: dark) {
              :root {
                --bg: #151821;
                --fg: #eef2f8;
                --muted: #9aa5b8;
                --border: #2c3342;
                --code-bg: #1c212d;
                --accent: #409cff;
              }
            }
            * { box-sizing: border-box; }
            body {
              margin: 0;
              padding: 28px 34px 48px;
              background: var(--bg);
              color: var(--fg);
              font: 15px/1.65 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
            }
            main { max-width: 820px; margin: 0 auto; }
            h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.35em 0 0.55em; font-weight: 650; }
            h1 { font-size: 1.9em; border-bottom: 1px solid var(--border); padding-bottom: 0.28em; }
            h2 { font-size: 1.45em; }
            h3 { font-size: 1.18em; }
            p, ul, ol, blockquote, pre, table { margin: 0.85em 0; }
            a { color: var(--accent); text-decoration: none; }
            code {
              font: 0.88em "SF Mono", ui-monospace, Menlo, monospace;
              background: var(--code-bg);
              padding: 0.14em 0.38em;
              border-radius: 5px;
            }
            pre {
              background: var(--code-bg);
              border: 1px solid var(--border);
              border-radius: 10px;
              padding: 12px 14px;
              overflow-x: auto;
            }
            pre code { background: none; padding: 0; }
            blockquote {
              border-left: 3px solid var(--accent);
              margin-left: 0;
              padding: 4px 14px;
              color: var(--muted);
            }
            table { border-collapse: collapse; width: 100%; font-size: 0.92em; }
            th, td { border: 1px solid var(--border); padding: 6px 10px; text-align: left; }
            th { background: var(--code-bg); font-weight: 600; }
            hr { border: 0; border-top: 1px solid var(--border); margin: 1.6em 0; }
            .badge {
              display: inline-block;
              font: 600 11px/1.2 -apple-system, sans-serif;
              letter-spacing: 0.04em;
              text-transform: uppercase;
              color: var(--accent);
              border: 1px solid var(--border);
              background: var(--code-bg);
              padding: 4px 9px;
              border-radius: 999px;
              margin-bottom: 10px;
            }
            .truncation-note { color: var(--muted); font-size: 0.85em; margin-top: 8px; }
          </style>
        </head>
        <body>
          <main>\(body)</main>
        </body>
        </html>
        """
    }

    private static func renderMermaidCard(content: String) -> String {
        "<div class=\"badge\">Mermaid Diagram</div><pre><code>\(escapeHTML(content))</code></pre>"
    }

    private static func renderTabularHTML(content: String, delimiter: Character) -> String {
        let rows = parseDelimited(content, delimiter: delimiter)
        guard let header = rows.first else {
            return "<div class=\"badge\">Empty Table</div>"
        }
        let maxPreviewRows = 500
        let bodyRows = Array(rows.dropFirst().prefix(maxPreviewRows))
        let totalDataRows = max(0, rows.count - 1)

        var html = "<div class=\"badge\">\(delimiter == "\t" ? "TSV" : "CSV") · \(totalDataRows) rows × \(header.count) cols</div>"
        html += "<table><thead><tr>"
        for cell in header {
            html += "<th>\(escapeHTML(cell))</th>"
        }
        html += "</tr></thead><tbody>"
        for row in bodyRows {
            html += "<tr>"
            for colIdx in 0..<header.count {
                let value = colIdx < row.count ? row[colIdx] : ""
                html += "<td>\(escapeHTML(value))</td>"
            }
            html += "</tr>"
        }
        html += "</tbody></table>"
        if totalDataRows > maxPreviewRows {
            html += "<p class=\"truncation-note\">Showing first \(maxPreviewRows) of \(totalDataRows) rows in Quick Look.</p>"
        }
        return html
    }

    private static func renderMarkdownHTML(content: String) -> String {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var idx = 0

        // Skip YAML frontmatter
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first == "---" {
            for i in 1..<lines.count {
                let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "..." {
                    idx = i + 1
                    break
                }
            }
        }

        var html = ""
        var inCode = false
        var codeFence = ""
        var codeBuffer: [String] = []
        var listKind: String?
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: " ")
            html += "<p>\(renderInline(joined))</p>"
            paragraphBuffer.removeAll()
        }

        func closeListIfNeeded() {
            if let kind = listKind {
                html += "</\(kind)>"
                listKind = nil
            }
        }

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if !inCode && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")) {
                flushParagraph()
                closeListIfNeeded()
                inCode = true
                codeFence = String(trimmed.prefix(3))
                codeBuffer.removeAll()
                idx += 1
                continue
            }

            if inCode {
                if trimmed.hasPrefix(codeFence) {
                    html += "<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>"
                    inCode = false
                    codeBuffer.removeAll()
                } else {
                    codeBuffer.append(line)
                }
                idx += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                closeListIfNeeded()
                idx += 1
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                closeListIfNeeded()
                html += "<hr>"
                idx += 1
                continue
            }

            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                if level >= 1 && level <= 6, trimmed.dropFirst(level).first == " " {
                    flushParagraph()
                    closeListIfNeeded()
                    let text = String(trimmed.dropFirst(level + 1)).trimmingCharacters(in: .whitespaces)
                    html += "<h\(level)>\(renderInline(text))</h\(level)>"
                    idx += 1
                    continue
                }
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                closeListIfNeeded()
                let quoteText = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                html += "<blockquote><p>\(renderInline(quoteText))</p></blockquote>"
                idx += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                if listKind != "ul" {
                    closeListIfNeeded()
                    html += "<ul>"
                    listKind = "ul"
                }
                let itemText = String(trimmed.dropFirst(2))
                html += "<li>\(renderInline(itemText))</li>"
                idx += 1
                continue
            }

            if let dotIdx = trimmed.firstIndex(of: "."),
               !trimmed[..<dotIdx].isEmpty,
               trimmed[..<dotIdx].allSatisfy(\.isNumber),
               trimmed.index(after: dotIdx) < trimmed.endIndex,
               trimmed[trimmed.index(after: dotIdx)] == " " {
                flushParagraph()
                if listKind != "ol" {
                    closeListIfNeeded()
                    html += "<ol>"
                    listKind = "ol"
                }
                let itemText = String(trimmed[trimmed.index(dotIdx, offsetBy: 2)...])
                html += "<li>\(renderInline(itemText))</li>"
                idx += 1
                continue
            }

            closeListIfNeeded()
            paragraphBuffer.append(trimmed)
            idx += 1
        }

        if inCode {
            html += "<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>"
        }
        flushParagraph()
        closeListIfNeeded()
        return html
    }

    private static func renderInline(_ raw: String) -> String {
        var text = escapeHTML(raw)

        // Inline code spans `...`
        if let codeRegex = try? NSRegularExpression(pattern: #"`([^`]+)`"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = codeRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<code>$1</code>")
        }
        // Links [label](url)
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = linkRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<a href=\"$2\">$1</a>")
        }
        // Bold **...**
        if let boldRegex = try? NSRegularExpression(pattern: #"\*\*([^*]+)\*\*"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = boldRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<strong>$1</strong>")
        }
        // Italic *...*
        if let emRegex = try? NSRegularExpression(pattern: #"\*([^*]+)\*"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = emRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<em>$1</em>")
        }
        return text
    }

    private static func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var idx = normalized.startIndex

        while idx < normalized.endIndex {
            let ch = normalized[idx]
            if inQuotes {
                if ch == "\"" {
                    let next = normalized.index(after: idx)
                    if next < normalized.endIndex && normalized[next] == "\"" {
                        field.append("\"")
                        idx = normalized.index(after: next)
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" && field.isEmpty {
                    inQuotes = true
                } else if ch == delimiter {
                    row.append(field)
                    field = ""
                } else if ch == "\n" {
                    row.append(field)
                    if !(row.count == 1 && row[0].isEmpty) {
                        rows.append(row)
                    }
                    row = []
                    field = ""
                } else {
                    field.append(ch)
                }
            }
            idx = normalized.index(after: idx)
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

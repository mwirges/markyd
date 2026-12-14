import Foundation

public enum UserCSSSanitizer {
    public static func sanitize(_ rawCSS: String) -> String {
        var result = rawCSS

        // Remove @import rules (including multiline or quoted/url forms)
        if let importRegex = try? NSRegularExpression(
            pattern: #"@import\b[^;]*;"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = importRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }

        // Neutralize external / file / protocol-relative url(...) references while preserving safe data: or local bundle refs
        if let urlRegex = try? NSRegularExpression(
            pattern: #"url\(\s*(['"]?)\s*(?:https?:|//|file:)[^)]*\)"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = urlRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "none")
        }

        // Neutralize legacy IE expression() just in case
        if let exprRegex = try? NSRegularExpression(
            pattern: #"expression\s*\([^)]*\)"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = exprRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "none")
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func loadSanitizedCSS(from path: String?) -> String? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: path)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let sanitized = sanitize(raw)
        return sanitized.isEmpty ? nil : sanitized
    }
}

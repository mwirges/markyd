import Foundation

public enum StandaloneHTMLBuilder {
    public static func build(
        title: String,
        bodyHTML: String,
        css: String,
        themeId: String,
        appearance: String,
        customCSS: String? = nil
    ) -> String {
        let escapedTitle = escapeHTML(title)
        let escapedTheme = escapeHTML(themeId)
        let escapedAppearance = escapeHTML(appearance == "light" ? "light" : "dark")
        let safeCSS = css.replacingOccurrences(of: "</style", with: "<\\/style", options: .caseInsensitive)
        let safeCustomCSS = customCSS?
            .replacingOccurrences(of: "</style", with: "<\\/style", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let customStyleBlock: String
        if let safeCustomCSS, !safeCustomCSS.isEmpty {
            customStyleBlock = "\n  <style id=\"markyd-user-css\">\n\(safeCustomCSS)\n  </style>"
        } else {
            customStyleBlock = ""
        }

        let fallbackBG = escapedAppearance == "light" ? "#f6f8fc" : "#161a22"

        return """
        <!DOCTYPE html>
        <html lang="en" data-theme="\(escapedTheme)" data-appearance="\(escapedAppearance)">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0">
          <meta name="color-scheme" content="light dark">
          <title>\(escapedTitle)</title>
          <style>
        \(safeCSS)
          html, body { background: var(--surface-base, \(fallbackBG)); }
          </style>\(customStyleBlock)
        </head>
        <body>
          <main id="markyd-root" class="markyd-document" role="main">
        \(bodyHTML)
          </main>
        </body>
        </html>
        """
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

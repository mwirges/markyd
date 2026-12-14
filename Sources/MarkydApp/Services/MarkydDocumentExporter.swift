import Foundation
import MarkydCore

public enum MarkydExportError: Error, LocalizedError, Sendable {
    case missingRenderOutput
    case noMermaidDiagrams
    case missingBundledStylesheet

    public var errorDescription: String? {
        switch self {
        case .missingRenderOutput:
            return "Could not capture rendered document output for export."
        case .noMermaidDiagrams:
            return "This document does not contain any rendered Mermaid diagrams."
        case .missingBundledStylesheet:
            return "Bundled Markyd stylesheet could not be loaded."
        }
    }
}

@MainActor
public final class MarkydDocumentExporter: DocumentExporter, @unchecked Sendable {
    public let supportedFormats: [ExportFormat] = [.pdf, .standaloneHTML, .mermaidSVG]

    private let webController: WebDocumentController
    private let themeId: String
    private let appearance: String
    private let customCSS: String?

    public init(
        webController: WebDocumentController,
        themeId: String,
        appearance: String,
        customCSS: String? = nil
    ) {
        self.webController = webController
        self.themeId = themeId
        self.appearance = appearance
        self.customCSS = customCSS
    }

    public func export(
        document: LoadedDocument,
        renderedHTML: String,
        format: ExportFormat,
        to destinationURL: URL
    ) async throws {
        switch format {
        case .pdf:
            let data = try await webController.exportPDFData()
            try data.write(to: destinationURL, options: .atomic)

        case .standaloneHTML:
            let htmlBody: String
            if renderedHTML.isEmpty {
                guard let payload = await webController.requestExportPayload() else {
                    throw MarkydExportError.missingRenderOutput
                }
                htmlBody = payload.html
            } else {
                htmlBody = renderedHTML
            }
            guard let cssURL = Bundle.main.resourceURL?
                .appendingPathComponent("WebBundle")
                .appendingPathComponent("markyd.css"),
                let css = try? String(contentsOf: cssURL, encoding: .utf8) else {
                throw MarkydExportError.missingBundledStylesheet
            }
            let fullHTML = StandaloneHTMLBuilder.build(
                title: document.source.displayTitle,
                bodyHTML: htmlBody,
                css: css,
                themeId: themeId,
                appearance: appearance,
                customCSS: customCSS
            )
            try fullHTML.write(to: destinationURL, atomically: true, encoding: .utf8)

        case .mermaidSVG:
            guard let payload = await webController.requestExportPayload(),
                  let primarySVG = payload.svgs.first else {
                throw MarkydExportError.noMermaidDiagrams
            }
            if payload.svgs.count == 1 {
                try primarySVG.write(to: destinationURL, atomically: true, encoding: .utf8)
            } else {
                try primarySVG.write(to: destinationURL, atomically: true, encoding: .utf8)
                let baseURL = destinationURL.deletingPathExtension()
                let ext = destinationURL.pathExtension.isEmpty ? "svg" : destinationURL.pathExtension
                for idx in 1..<payload.svgs.count {
                    let extraURL = URL(fileURLWithPath: "\(baseURL.path)-\(idx + 1).\(ext)")
                    try payload.svgs[idx].write(to: extraURL, atomically: true, encoding: .utf8)
                }
            }
        }
    }
}

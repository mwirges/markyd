import Foundation

public enum ExportFormat: String, Codable, CaseIterable, Sendable {
    case pdf
    case standaloneHTML
    case mermaidSVG
}

public protocol DocumentExporter: Sendable {
    var supportedFormats: [ExportFormat] { get }
    func export(
        document: LoadedDocument,
        renderedHTML: String,
        format: ExportFormat,
        to destinationURL: URL
    ) async throws
}

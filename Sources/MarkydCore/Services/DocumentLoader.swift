import Foundation

public struct LoadedDocument: Identifiable, Hashable, Sendable {
    public var id: String { token }
    public let token: String
    public let source: DocumentSource
    public let content: String
    public let detectedKind: DocumentKind
    public var overrideKind: DocumentKind?

    public var effectiveKind: DocumentKind {
        overrideKind ?? detectedKind
    }

    public init(
        token: String = UUID().uuidString,
        source: DocumentSource,
        content: String,
        detectedKind: DocumentKind,
        overrideKind: DocumentKind? = nil
    ) {
        self.token = token
        self.source = source
        self.content = content
        self.detectedKind = detectedKind
        self.overrideKind = overrideKind
    }
}

public enum DocumentLoaderError: Error, LocalizedError, Sendable {
    case fileNotFound(URL)
    case isDirectory(URL)
    case unreadableFile(URL, String)
    case unsupportedTextEncoding(URL)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "File not found: \(url.path)"
        case .isDirectory(let url):
            return "Expected a file, but found a directory: \(url.path)"
        case .unreadableFile(let url, let reason):
            return "Could not read \(url.lastPathComponent): \(reason)"
        case .unsupportedTextEncoding(let url):
            return "Could not decode \(url.lastPathComponent) as text."
        }
    }
}

public enum DocumentLoader {
    public static func load(url: URL, overrideKind: DocumentKind? = nil) throws -> LoadedDocument {
        let resolvedURL = url.standardizedFileURL
        let content = try readText(from: resolvedURL)
        let detectedKind = DocumentKind.detect(url: resolvedURL, content: content)
        return LoadedDocument(
            token: UUID().uuidString,
            source: .file(resolvedURL),
            content: content,
            detectedKind: detectedKind,
            overrideKind: overrideKind
        )
    }

    public static func loadStdin(
        id: UUID,
        title: String = "stdin",
        tempURL: URL,
        overrideKind: DocumentKind? = nil
    ) throws -> LoadedDocument {
        let resolvedURL = tempURL.standardizedFileURL
        let content = try readText(from: resolvedURL)
        let detectedKind = DocumentKind.detect(url: nil, content: content)
        return LoadedDocument(
            token: UUID().uuidString,
            source: .stdinBuffer(id: id, title: title, fileURL: resolvedURL),
            content: content,
            detectedKind: detectedKind,
            overrideKind: overrideKind
        )
    }

    public static func reload(_ existing: LoadedDocument) throws -> LoadedDocument {
        let resolvedURL = existing.source.fileURL.standardizedFileURL
        let content = try readText(from: resolvedURL)
        let detectedKind: DocumentKind
        switch existing.source {
        case .file(let url):
            detectedKind = DocumentKind.detect(url: url, content: content)
        case .stdinBuffer:
            detectedKind = DocumentKind.detect(url: nil, content: content)
        }
        return LoadedDocument(
            token: existing.token,
            source: existing.source,
            content: content,
            detectedKind: detectedKind,
            overrideKind: existing.overrideKind
        )
    }

    private static func readText(from url: URL) throws -> String {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw DocumentLoaderError.fileNotFound(url)
        }
        if isDirectory.boolValue {
            throw DocumentLoaderError.isDirectory(url)
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DocumentLoaderError.unreadableFile(url, error.localizedDescription)
        }

        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        throw DocumentLoaderError.unsupportedTextEncoding(url)
    }
}

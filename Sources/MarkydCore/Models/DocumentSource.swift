import Foundation

public enum DocumentSource: Hashable, Codable, Sendable {
    case file(URL)
    case stdinBuffer(id: UUID, title: String, fileURL: URL)

    public var displayTitle: String {
        switch self {
        case .file(let url):
            let name = url.lastPathComponent
            return name.isEmpty ? url.path : name
        case .stdinBuffer(_, let title, _):
            return title.isEmpty ? "stdin" : title
        }
    }

    public var fileURL: URL {
        switch self {
        case .file(let url):
            return url
        case .stdinBuffer(_, _, let fileURL):
            return fileURL
        }
    }

    public var revealableFileURL: URL? {
        switch self {
        case .file(let url):
            return url
        case .stdinBuffer:
            return nil
        }
    }

    public var baseDirectoryURL: URL? {
        switch self {
        case .file(let url):
            return url.deletingLastPathComponent()
        case .stdinBuffer:
            return nil
        }
    }
}

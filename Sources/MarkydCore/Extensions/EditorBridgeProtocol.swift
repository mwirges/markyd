import Foundation

public enum SourceSyncEvent: Codable, Equatable, Sendable {
    case cursorMoved(line: Int, column: Int)
    case selectionChanged(startLine: Int, endLine: Int)
    case contentEdited(text: String, version: Int)
    case scrollToSourceLine(Int)
}

public struct AnnotationAnchor: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let sourceLine: Int
    public let selectedText: String
    public let note: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        sourceLine: Int,
        selectedText: String,
        note: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceLine = sourceLine
        self.selectedText = selectedText
        self.note = note
        self.createdAt = createdAt
    }
}

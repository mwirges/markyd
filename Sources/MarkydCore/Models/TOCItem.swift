import Foundation

public struct TOCItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let level: Int
    public let title: String
    public let sourceLine: Int

    public init(id: String, level: Int, title: String, sourceLine: Int) {
        self.id = id
        self.level = level
        self.title = title
        self.sourceLine = sourceLine
    }
}

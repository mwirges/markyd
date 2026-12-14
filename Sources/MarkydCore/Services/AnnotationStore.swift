import Foundation

public struct AnnotationRepository: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = AnnotationRepository.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Markyd", isDirectory: true)
            .appendingPathComponent("annotations.json", isDirectory: false)
    }

    public func load(for documentURL: URL) -> [AnnotationAnchor] {
        let key = normalizeKey(for: documentURL)
        let all = loadAll()
        return (all[key] ?? []).sorted { lhs, rhs in
            if lhs.sourceLine != rhs.sourceLine {
                return lhs.sourceLine < rhs.sourceLine
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    @discardableResult
    public func add(_ anchor: AnnotationAnchor, for documentURL: URL) -> [AnnotationAnchor] {
        var all = loadAll()
        let key = normalizeKey(for: documentURL)
        var list = all[key] ?? []
        list.append(anchor)
        list.sort { lhs, rhs in
            if lhs.sourceLine != rhs.sourceLine {
                return lhs.sourceLine < rhs.sourceLine
            }
            return lhs.createdAt < rhs.createdAt
        }
        all[key] = list
        saveAll(all)
        return list
    }

    @discardableResult
    public func updateNote(id: UUID, note: String, for documentURL: URL) -> [AnnotationAnchor] {
        var all = loadAll()
        let key = normalizeKey(for: documentURL)
        var list = all[key] ?? []
        if let idx = list.firstIndex(where: { $0.id == id }) {
            let old = list[idx]
            list[idx] = AnnotationAnchor(
                id: old.id,
                sourceLine: old.sourceLine,
                selectedText: old.selectedText,
                note: note,
                createdAt: old.createdAt
            )
            all[key] = list
            saveAll(all)
        }
        return list
    }

    @discardableResult
    public func remove(id: UUID, for documentURL: URL) -> [AnnotationAnchor] {
        var all = loadAll()
        let key = normalizeKey(for: documentURL)
        var list = all[key] ?? []
        list.removeAll { $0.id == id }
        if list.isEmpty {
            all.removeValue(forKey: key)
        } else {
            all[key] = list
        }
        saveAll(all)
        return list
    }

    public func allFilesWithAnnotations() -> [URL] {
        loadAll()
            .filter { !$0.value.isEmpty }
            .keys
            .sorted()
            .map { URL(fileURLWithPath: $0) }
    }

    private func normalizeKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    private func loadAll() -> [String: [AnnotationAnchor]] {
        guard let data = try? Data(contentsOf: fileURL) else {
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: [AnnotationAnchor]].self, from: data)) ?? [:]
    }

    private func saveAll(_ map: [String: [AnnotationAnchor]]) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(map) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

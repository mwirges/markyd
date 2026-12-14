import Foundation

public struct NavigationLocation: Equatable, Hashable, Codable, Sendable {
    public let url: URL
    public let fragment: String?

    public init(url: URL, fragment: String? = nil) {
        self.url = url.standardizedFileURL
        let trimmed = fragment?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fragment = (trimmed?.isEmpty == false) ? trimmed : nil
    }
}

public struct NavigationHistory: Equatable, Sendable {
    public private(set) var entries: [NavigationLocation] = []
    public private(set) var currentIndex: Int = -1

    public init() {}

    public var current: NavigationLocation? {
        guard entries.indices.contains(currentIndex) else { return nil }
        return entries[currentIndex]
    }

    public var canGoBack: Bool {
        currentIndex > 0
    }

    public var canGoForward: Bool {
        currentIndex >= 0 && currentIndex + 1 < entries.count
    }

    public mutating func reset(to location: NavigationLocation) {
        entries = [location]
        currentIndex = 0
    }

    public mutating func visit(_ location: NavigationLocation) {
        if let current, current == location {
            return
        }
        if currentIndex >= 0 && currentIndex + 1 < entries.count {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }
        entries.append(location)
        currentIndex = entries.count - 1
    }

    @discardableResult
    public mutating func goBack() -> NavigationLocation? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return entries[currentIndex]
    }

    @discardableResult
    public mutating func goForward() -> NavigationLocation? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return entries[currentIndex]
    }
}

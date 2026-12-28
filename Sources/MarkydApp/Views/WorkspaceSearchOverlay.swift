import AppKit
import MarkydCore
import SwiftUI

/// Top-anchored Liquid Glass `⇧⌘F` Workspace Full-Text Search overlay.
@MainActor
public struct WorkspaceSearchOverlay: View {
    public let rootURLs: [URL]
    public let onSelectMatch: (WorkspaceSearchMatch, _ newTab: Bool) -> Void
    public let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var matches: [WorkspaceSearchMatch] = []
    @State private var selectedIndex: Int = 0
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>?
    @State private var keyMonitor: Any?
    @FocusState private var isSearchFocused: Bool

    public init(
        rootURLs: [URL],
        onSelectMatch: @escaping (WorkspaceSearchMatch, _ newTab: Bool) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.rootURLs = rootURLs
        self.onSelectMatch = onSelectMatch
        self.onDismiss = onDismiss
    }

    public init(
        rootURL: URL,
        onSelectMatch: @escaping (WorkspaceSearchMatch, _ newTab: Bool) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.init(rootURLs: [rootURL], onSelectMatch: onSelectMatch, onDismiss: onDismiss)
    }

    private var headerTitle: String {
        if rootURLs.count == 1, let only = rootURLs.first {
            return "Search in \(only.lastPathComponent)"
        }
        return "Search in \(rootURLs.count) folders"
    }

    private var emptyStateSubtitle: String {
        if rootURLs.count == 1, let only = rootURLs.first {
            return only.path
        }
        return rootURLs.map(\.lastPathComponent).joined(separator: ", ")
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.20)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.6)
                searchBar
                Divider().opacity(0.6)
                resultsList
                footerHints
            }
            .frame(width: 640)
            .frame(maxHeight: 500)
            .liquidGlassSurface(cornerRadius: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            .padding(.top, 58)
        }
        .onAppear {
            selectedIndex = 0
            installKeyMonitor()
            isSearchFocused = true
        }
        .onDisappear {
            searchTask?.cancel()
            removeKeyMonitor()
        }
        .onChange(of: query) { _, _ in
            scheduleSearch()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspaceSearchOverlay")
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text(headerTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
            Spacer()
            if isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("\(matches.count) match\(matches.count == 1 ? "" : "es")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.03))
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search text across workspace files…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .focused($isSearchFocused)
                .accessibilityIdentifier("workspaceSearchField")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var resultsList: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            emptyState(
                symbol: "doc.text.magnifyingglass",
                title: "Type to search across Markdown, Mermaid & CSV files",
                subtitle: emptyStateSubtitle
            )
        } else if matches.isEmpty && !isSearching {
            emptyState(
                symbol: "magnifyingglass",
                title: "No matches found",
                subtitle: "Try a shorter phrase or different folder."
            )
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                            matchRow(match, isSelected: index == selectedIndex)
                                .id(match.id)
                                .onTapGesture {
                                    selectedIndex = index
                                    onSelectMatch(match, NSEvent.modifierFlags.contains(.command))
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    guard matches.indices.contains(newIdx) else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(matches[newIdx].id, anchor: .center)
                    }
                }
            }
        }
    }

    private func emptyState(symbol: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 6) {
            Spacer(minLength: 28)
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 28)
        }
        .frame(maxWidth: .infinity, minHeight: 170)
    }

    private func matchRow(_ match: WorkspaceSearchMatch, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 10.5))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                Text(match.relativePath)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(":\(match.lineNumber)")
                    .font(.system(size: 11, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                Spacer()
            }

            Text(highlightedSnippet(for: match))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.38) : Color.clear, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([match.fileURL])
            }
        }
    }

    private func highlightedSnippet(for match: WorkspaceSearchMatch) -> AttributedString {
        var attr = AttributedString(match.lineText)
        let chars = Array(match.lineText)
        guard match.matchLength > 0,
              match.matchColumn >= 0,
              match.matchColumn + match.matchLength <= chars.count else {
            return attr
        }
        let start = match.lineText.index(match.lineText.startIndex, offsetBy: match.matchColumn)
        let end = match.lineText.index(start, offsetBy: match.matchLength)
        if let attrStart = AttributedString.Index(start, within: attr),
           let attrEnd = AttributedString.Index(end, within: attr) {
            attr[attrStart..<attrEnd].foregroundColor = .primary
            attr[attrStart..<attrEnd].backgroundColor = Color.accentColor.opacity(0.28)
        }
        return attr
    }

    private var footerHints: some View {
        HStack(spacing: 14) {
            hintBadge("↑↓", "Select")
            hintBadge("↩", "Jump to Line")
            hintBadge("⌘↩", "New Tab")
            Spacer()
            hintBadge("Esc", "Close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.035))
    }

    private func hintBadge(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let currentQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !currentQuery.isEmpty else {
            matches = []
            selectedIndex = 0
            isSearching = false
            return
        }

        isSearching = true
        let targetRoots = rootURLs
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let found = await WorkspaceSearchService.searchAsync(query: currentQuery, in: targetRoots)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                matches = found
                selectedIndex = 0
                isSearching = false
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.keyWindow != nil else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            switch event.keyCode {
            case 53: // Esc
                onDismiss()
                return nil
            case 125: // Down
                moveSelection(delta: 1)
                return nil
            case 126: // Up
                moveSelection(delta: -1)
                return nil
            case 36, 76: // Return
                if matches.indices.contains(selectedIndex) {
                    onSelectMatch(matches[selectedIndex], flags.contains(.command))
                }
                return nil
            default:
                if flags == .control && key == "n" {
                    moveSelection(delta: 1)
                    return nil
                }
                if flags == .control && key == "p" {
                    moveSelection(delta: -1)
                    return nil
                }
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func moveSelection(delta: Int) {
        guard !matches.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + matches.count) % matches.count
    }
}

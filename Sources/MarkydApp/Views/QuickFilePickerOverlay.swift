import AppKit
import MarkydCore
import SwiftUI

/// Top-anchored Liquid Glass `⌘K` Quick File Picker for browsing folders and fuzzy-opening
/// Markdown, Mermaid, and MultiMarkdown documents.
@MainActor
public struct QuickFilePickerOverlay: View {
    @Binding public var currentDirectoryURL: URL
    public let onOpenFile: (URL, _ newTab: Bool) -> Void
    public let onDismiss: () -> Void

    private enum PickerItem: Identifiable, Hashable {
        case parentDirectory(URL)
        case entry(QuickPickerEntry)

        var id: String {
            switch self {
            case .parentDirectory(let url):
                return "parent::\(url.path)"
            case .entry(let entry):
                return "entry::\(entry.url.path)"
            }
        }
    }

    @State private var query: String = ""
    @State private var entries: [QuickPickerEntry] = []
    @State private var selectedIndex: Int = 0
    @State private var keyMonitor: Any?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    public init(
        currentDirectoryURL: Binding<URL>,
        onOpenFile: @escaping (URL, _ newTab: Bool) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self._currentDirectoryURL = currentDirectoryURL
        self.onOpenFile = onOpenFile
        self.onDismiss = onDismiss
    }

    private var parentDirectoryURL: URL? {
        QuickFilePickerCatalog.parentDirectory(of: currentDirectoryURL)
    }

    private var visibleItems: [PickerItem] {
        var result: [PickerItem] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let parent = parentDirectoryURL {
            result.append(.parentDirectory(parent))
        }
        result.append(contentsOf: entries.map(PickerItem.entry))
        return result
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
                breadcrumbBar
                Divider().opacity(0.6)
                searchBar
                Divider().opacity(0.6)
                resultsList
                footerHints
            }
            .frame(width: 600)
            .frame(maxHeight: 460)
            .liquidGlassSurface(cornerRadius: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            .padding(.top, 58)
        }
        .onAppear {
            reloadEntries()
            installKeyMonitor()
            isSearchFocused = true
        }
        .onDisappear {
            searchTask?.cancel()
            removeKeyMonitor()
        }
        .onChange(of: query) { _, _ in
            reloadEntries()
        }
        .onChange(of: currentDirectoryURL) { _, _ in
            reloadEntries()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickFilePickerOverlay")
    }

    // MARK: - Subviews

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(breadcrumbSegments(), id: \.url) { segment in
                        Button {
                            navigateToDirectory(segment.url)
                        } label: {
                            Text(segment.label)
                                .font(.system(size: 11.5, weight: segment.url == currentDirectoryURL.standardizedFileURL ? .semibold : .regular))
                                .foregroundStyle(segment.url == currentDirectoryURL.standardizedFileURL ? .primary : .secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)

                        if segment.url != currentDirectoryURL.standardizedFileURL {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                navigateUp()
            } label: {
                Label("Up", systemImage: "arrow.up")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .disabled(parentDirectoryURL == nil)
            .help("Parent Directory (Backspace when empty)")
            .accessibilityIdentifier("quickPickerUpButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Filter files or open folder…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .focused($isSearchFocused)
                .accessibilityIdentifier("quickPickerSearchField")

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
        if visibleItems.isEmpty {
            VStack(spacing: 8) {
                Spacer(minLength: 24)
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(query.isEmpty ? "No Markdown or Mermaid files here" : "No matching files or folders")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, minHeight: 150)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                            rowView(item: item, isSelected: index == selectedIndex)
                                .id(item.id)
                                .onTapGesture {
                                    selectedIndex = index
                                    activateItem(item, newTab: NSEvent.modifierFlags.contains(.command))
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    guard visibleItems.indices.contains(newIdx) else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(visibleItems[newIdx].id, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(item: PickerItem, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .parentDirectory(let parentURL):
                Image(systemName: "arrow.turn.left.up")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)

                Text("..")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                Text(parentURL.lastPathComponent.isEmpty ? "/" : parentURL.lastPathComponent)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Spacer()

                Text("Parent")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

            case .entry(let entry):
                Image(systemName: iconName(for: entry))
                    .font(.system(size: 13))
                    .foregroundStyle(entry.isDirectory ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && entry.relativePath != entry.name {
                        Text(entry.relativePath)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

                Spacer(minLength: 8)

                if entry.isDirectory {
                    if let count = entry.childDocumentCount {
                        Text("\(count)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                } else if let kind = entry.documentKind {
                    Text(kind.displayName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }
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
            if case .entry(let entry) = item {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                }
            }
        }
    }

    private var footerHints: some View {
        HStack(spacing: 14) {
            hintBadge("↑↓", "Select")
            hintBadge("↩", "Open / Enter")
            hintBadge("⌘↩", "New Tab")
            hintBadge("→", "Enter Folder")
            hintBadge("⌫", "Up Dir")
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

    // MARK: - Actions & Directory Loading

    private func reloadEntries() {
        let dir = currentDirectoryURL
        let currentQuery = query
        searchTask?.cancel()
        searchTask = Task {
            let results = await Task.detached(priority: .userInitiated) {
                QuickFilePickerCatalog.listDirectory(dir, query: currentQuery)
            }.value
            guard !Task.isCancelled else { return }
            self.entries = results
            if currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               parentDirectoryURL != nil,
               results.count > 0 {
                // Default highlight to first real entry below `..` when available.
                self.selectedIndex = min(1, self.visibleItems.count - 1)
            } else {
                self.selectedIndex = 0
            }
        }
    }

    private func navigateToDirectory(_ url: URL) {
        currentDirectoryURL = url.standardizedFileURL
        query = ""
        isSearchFocused = true
    }

    private func navigateUp() {
        guard let parent = parentDirectoryURL else { return }
        navigateToDirectory(parent)
    }

    private func activateSelected(newTab: Bool) {
        guard visibleItems.indices.contains(selectedIndex) else { return }
        activateItem(visibleItems[selectedIndex], newTab: newTab)
    }

    private func activateItem(_ item: PickerItem, newTab: Bool) {
        switch item {
        case .parentDirectory(let parentURL):
            navigateToDirectory(parentURL)
        case .entry(let entry):
            if entry.isDirectory {
                navigateToDirectory(entry.url)
            } else {
                onOpenFile(entry.url, newTab)
                onDismiss()
            }
        }
    }

    private func enterSelectedFolderIfPossible() -> Bool {
        guard visibleItems.indices.contains(selectedIndex) else { return false }
        if case .entry(let entry) = visibleItems[selectedIndex], entry.isDirectory {
            navigateToDirectory(entry.url)
            return true
        }
        return false
    }

    // MARK: - Keyboard Navigation Monitor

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

            case 125: // Down arrow
                moveSelection(delta: 1)
                return nil

            case 126: // Up arrow
                moveSelection(delta: -1)
                return nil

            case 36, 76: // Return / Enter
                activateSelected(newTab: flags.contains(.command))
                return nil

            case 124: // Right arrow
                if query.isEmpty || flags.contains(.command) {
                    if enterSelectedFolderIfPossible() {
                        return nil
                    }
                }
                return event

            case 51: // Backspace
                if query.isEmpty && parentDirectoryURL != nil {
                    navigateUp()
                    return nil
                }
                return event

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
        let count = visibleItems.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    private func iconName(for entry: QuickPickerEntry) -> String {
        if entry.isDirectory {
            return "folder.fill"
        }
        switch entry.documentKind {
        case .mermaid:
            return "point.3.connected.trianglepath.dotted"
        case .tabular:
            return "tablecells"
        case .markdown, .multiMarkdown, .none:
            return "doc.text"
        }
    }

    private func breadcrumbSegments() -> [(label: String, url: URL)] {
        let standardized = currentDirectoryURL.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let components = standardized.pathComponents

        var segments: [(label: String, url: URL)] = []
        var running = URL(fileURLWithPath: "/")
        for component in components {
            if component == "/" {
                segments.append(("/", running))
            } else {
                running = running.appendingPathComponent(component)
                segments.append((component, running.standardizedFileURL))
            }
        }

        if standardized.path.hasPrefix(home.path),
           let homeIdx = segments.firstIndex(where: { $0.url == home }) {
            let tail = segments.suffix(from: homeIdx + 1)
            return [("~", home)] + tail
        }
        return Array(segments.suffix(5))
    }
}

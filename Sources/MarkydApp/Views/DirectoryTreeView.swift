import AppKit
import MarkydCore
import SwiftUI

/// Collapsible workspace file tree displaying Markdown and Mermaid files across one or more opened folders.
@MainActor
public struct DirectoryTreeView: View {
    public let workspaceRoots: [WorkspaceNode]
    public let activeFileURL: URL?
    public let onSelectFile: (URL, _ newTab: Bool) -> Void
    public let onOpenFolder: () -> Void
    public let onRefreshFolder: (URL) -> Void
    public let onRefreshAllFolders: () -> Void
    public let onRemoveFolder: (URL) -> Void
    public let onRevealInFinder: (URL) -> Void

    @State private var filterText: String = ""
    @State private var collapsedRootFolders: Set<URL> = []
    @State private var expandedDirectories: Set<URL> = []

    public init(
        workspaceRoots: [WorkspaceNode],
        activeFileURL: URL?,
        onSelectFile: @escaping (URL, _ newTab: Bool) -> Void,
        onOpenFolder: @escaping () -> Void,
        onRefreshFolder: @escaping (URL) -> Void,
        onRefreshAllFolders: @escaping () -> Void,
        onRemoveFolder: @escaping (URL) -> Void,
        onRevealInFinder: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    ) {
        self.workspaceRoots = workspaceRoots
        self.activeFileURL = activeFileURL
        self.onSelectFile = onSelectFile
        self.onOpenFolder = onOpenFolder
        self.onRefreshFolder = onRefreshFolder
        self.onRefreshAllFolders = onRefreshAllFolders
        self.onRemoveFolder = onRemoveFolder
        self.onRevealInFinder = onRevealInFinder
    }

    private var trimmedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isFiltering: Bool {
        !trimmedFilter.isEmpty
    }

    private var duplicateRootNames: Set<String> {
        var counts: [String: Int] = [:]
        for root in workspaceRoots {
            counts[root.name, default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    public var body: some View {
        VStack(spacing: 8) {
            if !workspaceRoots.isEmpty {
                foldersHeader
                filterField

                let sections = visibleSections
                if isFiltering && sections.isEmpty {
                    emptyState(
                        icon: "doc.text.magnifyingglass",
                        title: "No Matching Files",
                        subtitle: "Try a different filename filter."
                    )
                } else {
                    let duplicates = duplicateRootNames
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(sections) { section in
                                let isExpanded = isFiltering || !collapsedRootFolders.contains(section.root.url)
                                let disambiguator = duplicates.contains(section.root.name)
                                    ? parentDisambiguator(for: section.root.url)
                                    : nil

                                WorkspaceRootSectionHeader(
                                    root: section.root,
                                    disambiguator: disambiguator,
                                    isExpanded: isExpanded,
                                    onToggleExpand: {
                                        withAnimation(.snappy(duration: 0.16)) {
                                            if collapsedRootFolders.contains(section.root.url) {
                                                collapsedRootFolders.remove(section.root.url)
                                            } else {
                                                collapsedRootFolders.insert(section.root.url)
                                            }
                                        }
                                    },
                                    onRefresh: { onRefreshFolder(section.root.url) },
                                    onRemove: { onRemoveFolder(section.root.url) },
                                    onRevealInFinder: { onRevealInFinder(section.root.url) }
                                )

                                if isExpanded {
                                    if section.children.isEmpty {
                                        Text("No supported files")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.tertiary)
                                            .padding(.leading, 28)
                                            .padding(.vertical, 4)
                                    } else {
                                        ForEach(section.children) { node in
                                            WorkspaceNodeRow(
                                                node: node,
                                                depth: 1,
                                                activeFileURL: activeFileURL,
                                                forceExpandAll: isFiltering,
                                                expandedDirectories: $expandedDirectories,
                                                onSelectFile: onSelectFile,
                                                onRevealInFinder: onRevealInFinder
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                }
            } else {
                emptyFolderPrompt
            }
        }
        .accessibilityIdentifier("directoryTreeView")
        .onChange(of: workspaceRoots.map(\.url)) { _, validURLs in
            let validSet = Set(validURLs)
            collapsedRootFolders = collapsedRootFolders.intersection(validSet)
        }
    }

    private struct FolderSection: Identifiable {
        var id: URL { root.url }
        let root: WorkspaceNode
        let children: [WorkspaceNode]
    }

    private var visibleSections: [FolderSection] {
        if !isFiltering {
            return workspaceRoots.map { FolderSection(root: $0, children: $0.children ?? []) }
        }
        return workspaceRoots.compactMap { root in
            let filtered = filteredChildren(of: root)
            guard !filtered.isEmpty else { return nil }
            return FolderSection(root: root, children: filtered)
        }
    }

    private var foldersHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(workspaceRoots.count > 1 ? "Folders (\(workspaceRoots.count))" : "Folders")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer()
            Button(action: onRefreshAllFolders) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help("Refresh All Folders")

            Button(action: onOpenFolder) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help("Add Folder… (⇧⌘O)")
            .accessibilityIdentifier("sidebarAddFolderButton")
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Filter files…", text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .padding(.horizontal, 10)
    }

    private var emptyFolderPrompt: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "folder")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No Folder Open")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Open one or more folders to browse Markdown and Mermaid documents.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Button("Open Folder…", action: onOpenFolder)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func parentDisambiguator(for url: URL) -> String? {
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? nil : parent
    }

    private func filteredChildren(of root: WorkspaceNode) -> [WorkspaceNode] {
        let query = trimmedFilter
        guard !query.isEmpty else {
            return root.children ?? []
        }
        return (root.children ?? []).compactMap { filterNode($0, query: query) }
    }

    private func filterNode(_ node: WorkspaceNode, query: String) -> WorkspaceNode? {
        if !node.isDirectory {
            return node.name.localizedCaseInsensitiveContains(query) ? node : nil
        }
        let filtered = (node.children ?? []).compactMap { filterNode($0, query: query) }
        if filtered.isEmpty {
            return nil
        }
        return WorkspaceNode(url: node.url, name: node.name, isDirectory: true, children: filtered)
    }
}

@MainActor
private struct WorkspaceRootSectionHeader: View {
    let root: WorkspaceNode
    let disambiguator: String?
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onRefresh: () -> Void
    let onRemove: () -> Void
    let onRevealInFinder: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onToggleExpand) {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(root.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let disambiguator {
                        Text(disambiguator)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovering {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh Folder")
            }

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1.0 : 0.4)
            .help("Remove Folder")
            .accessibilityIdentifier("removeFolderButton_\(root.name)")
        }
        .padding(.vertical, 4.5)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.05) : Color.clear)
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .contextMenu {
            Button("Reveal in Finder", action: onRevealInFinder)
            Button("Refresh Folder", action: onRefresh)
            Divider()
            Button("Remove Folder", action: onRemove)
        }
    }
}

@MainActor
private struct WorkspaceNodeRow: View {
    let node: WorkspaceNode
    let depth: Int
    let activeFileURL: URL?
    let forceExpandAll: Bool
    @Binding var expandedDirectories: Set<URL>
    let onSelectFile: (URL, _ newTab: Bool) -> Void
    let onRevealInFinder: (URL) -> Void

    private var isExpanded: Bool {
        forceExpandAll || expandedDirectories.contains(node.url)
    }

    private var isActiveFile: Bool {
        guard !node.isDirectory, let activeFileURL else { return false }
        return activeFileURL.standardizedFileURL == node.url.standardizedFileURL
    }

    var body: some View {
        if node.isDirectory {
            directoryRow
            if isExpanded, let children = node.children {
                ForEach(children) { child in
                    WorkspaceNodeRow(
                        node: child,
                        depth: depth + 1,
                        activeFileURL: activeFileURL,
                        forceExpandAll: forceExpandAll,
                        expandedDirectories: $expandedDirectories,
                        onSelectFile: onSelectFile,
                        onRevealInFinder: onRevealInFinder
                    )
                }
            }
        } else {
            fileRow
        }
    }

    private var directoryRow: some View {
        Button {
            withAnimation(.snappy(duration: 0.16)) {
                if expandedDirectories.contains(node.url) {
                    expandedDirectories.remove(node.url)
                } else {
                    expandedDirectories.insert(node.url)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Image(systemName: isExpanded ? "folder.fill" : "folder")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text(node.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4.5)
            .padding(.horizontal, 6)
            .padding(.leading, CGFloat(depth) * 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Reveal in Finder") {
                onRevealInFinder(node.url)
            }
        }
    }

    private var fileRow: some View {
        Button {
            let newTab = NSEvent.modifierFlags.contains(.command)
            onSelectFile(node.url, newTab)
        } label: {
            HStack(spacing: 6) {
                Spacer().frame(width: 12)
                Image(systemName: iconName(for: node.url))
                    .font(.system(size: 11.5))
                    .foregroundStyle(isActiveFile ? Color.accentColor : .secondary)
                Text(node.name)
                    .font(.system(size: 12, weight: isActiveFile ? .semibold : .regular))
                    .foregroundStyle(isActiveFile ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4.5)
            .padding(.horizontal, 6)
            .padding(.leading, CGFloat(depth) * 12)
            .background {
                if isActiveFile {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.75)
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in Current Tab") {
                onSelectFile(node.url, false)
            }
            Button("Open in New Tab") {
                onSelectFile(node.url, true)
            }
            Divider()
            Button("Reveal in Finder") {
                onRevealInFinder(node.url)
            }
        }
    }

    private func iconName(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mmd":
            return "point.3.connected.trianglepath.dotted"
        case "csv", "tsv":
            return "tablecells"
        default:
            return "doc.text"
        }
    }
}

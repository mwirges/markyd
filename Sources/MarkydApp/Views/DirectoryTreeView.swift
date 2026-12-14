import AppKit
import MarkydCore
import SwiftUI

/// Collapsible workspace file tree displaying Markdown and Mermaid files in the opened folder.
@MainActor
public struct DirectoryTreeView: View {
    public let rootNode: WorkspaceNode?
    public let activeFileURL: URL?
    public let onSelectFile: (URL, _ newTab: Bool) -> Void
    public let onOpenFolder: () -> Void
    public let onRefreshFolder: () -> Void

    @State private var filterText: String = ""
    @State private var expandedDirectories: Set<URL> = []

    public init(
        rootNode: WorkspaceNode?,
        activeFileURL: URL?,
        onSelectFile: @escaping (URL, _ newTab: Bool) -> Void,
        onOpenFolder: @escaping () -> Void,
        onRefreshFolder: @escaping () -> Void
    ) {
        self.rootNode = rootNode
        self.activeFileURL = activeFileURL
        self.onSelectFile = onSelectFile
        self.onOpenFolder = onOpenFolder
        self.onRefreshFolder = onRefreshFolder
    }

    public var body: some View {
        VStack(spacing: 8) {
            if let rootNode {
                rootHeader(rootNode)
                filterField

                let children = filteredChildren(of: rootNode)
                if children.isEmpty {
                    emptyState(
                        icon: "doc.text.magnifyingglass",
                        title: filterText.isEmpty ? "No Markdown Files" : "No Matching Files",
                        subtitle: filterText.isEmpty
                            ? "This folder does not contain .md or .mmd files."
                            : "Try a different filename filter."
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(children) { node in
                                WorkspaceNodeRow(
                                    node: node,
                                    depth: 0,
                                    activeFileURL: activeFileURL,
                                    forceExpandAll: !filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                    expandedDirectories: $expandedDirectories,
                                    onSelectFile: onSelectFile
                                )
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
        .onChange(of: rootNode?.url) { _, newURL in
            if let newURL {
                expandedDirectories = [newURL]
            }
        }
    }

    private func rootHeader(_ root: WorkspaceNode) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(root.name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(action: onRefreshFolder) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help("Refresh Folder")

            Button(action: onOpenFolder) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help("Open Different Folder… (⇧⌘O)")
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
            Text("Open a folder to browse Markdown and Mermaid documents.")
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

    private func filteredChildren(of root: WorkspaceNode) -> [WorkspaceNode] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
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
private struct WorkspaceNodeRow: View {
    let node: WorkspaceNode
    let depth: Int
    let activeFileURL: URL?
    let forceExpandAll: Bool
    @Binding var expandedDirectories: Set<URL>
    let onSelectFile: (URL, _ newTab: Bool) -> Void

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
                        onSelectFile: onSelectFile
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
                NSWorkspace.shared.activateFileViewerSelecting([node.url])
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
                NSWorkspace.shared.activateFileViewerSelecting([node.url])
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

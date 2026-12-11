import MarkydCore
import SwiftUI

public enum SidebarMode: String, CaseIterable, Sendable {
    case outline
    case files
}

/// Left Liquid Glass sidebar container switching between Document Outline (TOC)
/// and Workspace Directory Tree.
@MainActor
public struct SidebarContainerView: View {
    @Binding public var mode: SidebarMode
    public let tocItems: [TOCItem]
    public let activeHeadingID: String?
    public let workspaceRoot: WorkspaceNode?
    public let activeFileURL: URL?
    public let onSelectHeading: (String) -> Void
    public let onSelectFile: (URL, _ newTab: Bool) -> Void
    public let onOpenFolder: () -> Void
    public let onRefreshFolder: () -> Void

    public init(
        mode: Binding<SidebarMode>,
        tocItems: [TOCItem],
        activeHeadingID: String?,
        workspaceRoot: WorkspaceNode?,
        activeFileURL: URL?,
        onSelectHeading: @escaping (String) -> Void,
        onSelectFile: @escaping (URL, _ newTab: Bool) -> Void,
        onOpenFolder: @escaping () -> Void,
        onRefreshFolder: @escaping () -> Void
    ) {
        self._mode = mode
        self.tocItems = tocItems
        self.activeHeadingID = activeHeadingID
        self.workspaceRoot = workspaceRoot
        self.activeFileURL = activeFileURL
        self.onSelectHeading = onSelectHeading
        self.onSelectFile = onSelectFile
        self.onOpenFolder = onOpenFolder
        self.onRefreshFolder = onRefreshFolder
    }

    public var body: some View {
        VStack(spacing: 10) {
            modeSwitcher
                .padding(.top, 42)
                .padding(.horizontal, 10)

            switch mode {
            case .outline:
                TOCSidebarView(
                    items: tocItems,
                    activeHeadingID: activeHeadingID,
                    onSelectHeading: onSelectHeading
                )
            case .files:
                DirectoryTreeView(
                    rootNode: workspaceRoot,
                    activeFileURL: activeFileURL,
                    onSelectFile: onSelectFile,
                    onOpenFolder: onOpenFolder,
                    onRefreshFolder: onRefreshFolder
                )
            }
        }
        .padding(.bottom, 10)
        .frame(width: 256)
        .frame(maxHeight: .infinity)
        .liquidGlassSurface(cornerRadius: 16)
        .padding(.leading, 10)
        .padding(.vertical, 10)
        .accessibilityIdentifier("sidebarContainer")
    }

    private var modeSwitcher: some View {
        Picker("Sidebar Mode", selection: $mode) {
            Label("Outline", systemImage: "list.bullet.indent")
                .tag(SidebarMode.outline)
            Label("Files", systemImage: "folder")
                .tag(SidebarMode.files)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("sidebarModePicker")
    }
}

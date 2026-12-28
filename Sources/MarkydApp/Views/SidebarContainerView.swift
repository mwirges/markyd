import AppKit
import MarkydCore
import SwiftUI

public enum SidebarMode: String, CaseIterable, Sendable {
    case outline
    case files
    case annotations
}

/// Left Liquid Glass sidebar container switching between Document Outline (TOC),
/// Workspace Directory Tree, and Highlights & Notes.
@MainActor
public struct SidebarContainerView: View {
    @Binding public var mode: SidebarMode
    public let tocItems: [TOCItem]
    public let activeHeadingID: String?
    public let workspaceRoots: [WorkspaceNode]
    public let activeFileURL: URL?
    public let annotations: [AnnotationAnchor]
    public let selectedAnnotationID: UUID?
    public let onSelectHeading: (String) -> Void
    public let onSelectFile: (URL, _ newTab: Bool) -> Void
    public let onOpenFolder: () -> Void
    public let onRefreshFolder: (URL) -> Void
    public let onRefreshAllFolders: () -> Void
    public let onRemoveFolder: (URL) -> Void
    public let onRevealInFinder: (URL) -> Void
    public let onSelectAnnotation: (AnnotationAnchor) -> Void
    public let onUpdateAnnotationNote: (UUID, String) -> Void
    public let onDeleteAnnotation: (UUID) -> Void

    public init(
        mode: Binding<SidebarMode>,
        tocItems: [TOCItem],
        activeHeadingID: String?,
        workspaceRoots: [WorkspaceNode],
        activeFileURL: URL?,
        annotations: [AnnotationAnchor] = [],
        selectedAnnotationID: UUID? = nil,
        onSelectHeading: @escaping (String) -> Void,
        onSelectFile: @escaping (URL, _ newTab: Bool) -> Void,
        onOpenFolder: @escaping () -> Void,
        onRefreshFolder: @escaping (URL) -> Void,
        onRefreshAllFolders: @escaping () -> Void,
        onRemoveFolder: @escaping (URL) -> Void,
        onRevealInFinder: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
        onSelectAnnotation: @escaping (AnnotationAnchor) -> Void = { _ in },
        onUpdateAnnotationNote: @escaping (UUID, String) -> Void = { _, _ in },
        onDeleteAnnotation: @escaping (UUID) -> Void = { _ in }
    ) {
        self._mode = mode
        self.tocItems = tocItems
        self.activeHeadingID = activeHeadingID
        self.workspaceRoots = workspaceRoots
        self.activeFileURL = activeFileURL
        self.annotations = annotations
        self.selectedAnnotationID = selectedAnnotationID
        self.onSelectHeading = onSelectHeading
        self.onSelectFile = onSelectFile
        self.onOpenFolder = onOpenFolder
        self.onRefreshFolder = onRefreshFolder
        self.onRefreshAllFolders = onRefreshAllFolders
        self.onRemoveFolder = onRemoveFolder
        self.onRevealInFinder = onRevealInFinder
        self.onSelectAnnotation = onSelectAnnotation
        self.onUpdateAnnotationNote = onUpdateAnnotationNote
        self.onDeleteAnnotation = onDeleteAnnotation
    }

    public var body: some View {
        VStack(spacing: 10) {
            modeSwitcher
                .padding(.top, 10)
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
                    workspaceRoots: workspaceRoots,
                    activeFileURL: activeFileURL,
                    onSelectFile: onSelectFile,
                    onOpenFolder: onOpenFolder,
                    onRefreshFolder: onRefreshFolder,
                    onRefreshAllFolders: onRefreshAllFolders,
                    onRemoveFolder: onRemoveFolder,
                    onRevealInFinder: onRevealInFinder
                )
            case .annotations:
                AnnotationsSidebarView(
                    annotations: annotations,
                    selectedAnnotationID: selectedAnnotationID,
                    onSelectAnnotation: onSelectAnnotation,
                    onUpdateNote: onUpdateAnnotationNote,
                    onDeleteAnnotation: onDeleteAnnotation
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
            Label("Notes", systemImage: "highlighter")
                .tag(SidebarMode.annotations)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("sidebarModePicker")
    }
}

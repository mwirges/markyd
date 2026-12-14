import AppKit
import MarkydCore
import SwiftUI

/// Liquid Glass sidebar listing document highlights and editable notes (`AnnotationAnchor`).
@MainActor
public struct AnnotationsSidebarView: View {
    public let annotations: [AnnotationAnchor]
    public let selectedAnnotationID: UUID?
    public let onSelectAnnotation: (AnnotationAnchor) -> Void
    public let onUpdateNote: (UUID, String) -> Void
    public let onDeleteAnnotation: (UUID) -> Void

    @State private var editingID: UUID?
    @State private var draftNote: String = ""

    public init(
        annotations: [AnnotationAnchor],
        selectedAnnotationID: UUID?,
        onSelectAnnotation: @escaping (AnnotationAnchor) -> Void,
        onUpdateNote: @escaping (UUID, String) -> Void,
        onDeleteAnnotation: @escaping (UUID) -> Void
    ) {
        self.annotations = annotations
        self.selectedAnnotationID = selectedAnnotationID
        self.onSelectAnnotation = onSelectAnnotation
        self.onUpdateNote = onUpdateNote
        self.onDeleteAnnotation = onDeleteAnnotation
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Highlights & Notes")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if !annotations.isEmpty {
                    Text("\(annotations.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if annotations.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "highlighter")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("No highlights yet")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Select text in the document and click Highlight to save notes.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(annotations) { anchor in
                            annotationCard(anchor)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
            }
        }
        .accessibilityIdentifier("annotationsSidebar")
    }

    private func annotationCard(_ anchor: AnnotationAnchor) -> some View {
        let isSelected = anchor.id == selectedAnnotationID
        let isEditing = editingID == anchor.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    onSelectAnnotation(anchor)
                } label: {
                    Text("Line \(anchor.sourceLine)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    if isEditing {
                        onUpdateNote(anchor.id, draftNote)
                        editingID = nil
                    } else {
                        draftNote = anchor.note
                        editingID = anchor.id
                    }
                } label: {
                    Image(systemName: isEditing ? "checkmark.circle.fill" : "square.and.pencil")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isEditing ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help(isEditing ? "Save Note" : "Edit Note")

                Button {
                    onDeleteAnnotation(anchor.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete Highlight")
            }

            Button {
                onSelectAnnotation(anchor)
            } label: {
                Text("“\(anchor.selectedText)”")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if isEditing {
                TextField("Add a note…", text: $draftNote, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .lineLimit(1...4)
                    .onSubmit {
                        onUpdateNote(anchor.id, draftNote)
                        editingID = nil
                    }
            } else if !anchor.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(anchor.note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }
}

import AppKit
import MarkydCore
import SwiftUI

/// Liquid Glass raw source inspector with line numbers, quick filter, copy, and external editor launch.
@MainActor
public struct RawSourceView: View {
    public let document: LoadedDocument
    public let onOpenExternalEditor: () -> Void
    public let onCloseRawSource: () -> Void
    public let onRevealInFinder: (() -> Void)?

    @State private var filterText: String = ""
    @State private var copiedFeedback: Bool = false

    public init(
        document: LoadedDocument,
        onOpenExternalEditor: @escaping () -> Void,
        onCloseRawSource: @escaping () -> Void,
        onRevealInFinder: (() -> Void)? = nil
    ) {
        self.document = document
        self.onOpenExternalEditor = onOpenExternalEditor
        self.onCloseRawSource = onCloseRawSource
        self.onRevealInFinder = onRevealInFinder
    }

    private var indexedLines: [(number: Int, text: String)] {
        let normalized = document.content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let all = normalized.components(separatedBy: "\n").enumerated().map { ($0.offset + 1, $0.element) }
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter { $0.1.localizedCaseInsensitiveContains(trimmed) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.45)

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(indexedLines, id: \.number) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("\(line.number)")
                                .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .frame(width: 44, alignment: .trailing)

                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 1)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
        }
        .frame(maxWidth: 1040, maxHeight: .infinity)
        .liquidGlassSurface(cornerRadius: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .contextMenu {
            if let fileURL = document.source.revealableFileURL {
                Button("Reveal in Finder") {
                    if let onRevealInFinder {
                        onRevealInFinder()
                    } else {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                }
            }
        }
        .accessibilityIdentifier("rawSourceView")
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Label("Raw Source", systemImage: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            Text(document.effectiveKind.displayName)
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Filter lines…", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 150)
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
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(document.content, forType: .string)
                copiedFeedback = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    copiedFeedback = false
                }
            } label: {
                Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                onOpenExternalEditor()
            } label: {
                Label("Open in Editor", systemImage: "square.and.pencil")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open in External Editor (⌥⌘E)")

            Button {
                onCloseRawSource()
            } label: {
                Label("Rendered", systemImage: "eye")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Back to Rendered View (⌥⌘U)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

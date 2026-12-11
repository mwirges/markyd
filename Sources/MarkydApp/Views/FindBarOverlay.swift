import SwiftUI

/// Floating macOS 26 Liquid Glass search overlay (`⌘F`) positioned at the top-right
/// of the active document viewport.
@MainActor
public struct FindBarOverlay: View {
    @Binding public var query: String
    public let activeIndex: Int
    public let totalCount: Int
    public let onQueryChange: (String) -> Void
    public let onFindNext: () -> Void
    public let onFindPrevious: () -> Void
    public let onClose: () -> Void

    @FocusState private var isSearchFocused: Bool

    public init(
        query: Binding<String>,
        activeIndex: Int,
        totalCount: Int,
        onQueryChange: @escaping (String) -> Void,
        onFindNext: @escaping () -> Void,
        onFindPrevious: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self._query = query
        self.activeIndex = activeIndex
        self.totalCount = totalCount
        self.onQueryChange = onQueryChange
        self.onFindNext = onFindNext
        self.onFindPrevious = onFindPrevious
        self.onClose = onClose
    }

    private var counterLabel: String {
        if query.isEmpty {
            return ""
        }
        if totalCount == 0 {
            return "No matches"
        }
        return "\(activeIndex + 1) of \(totalCount)"
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Find in document…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .frame(width: 190)
                .focused($isSearchFocused)
                .onChange(of: query) { _, newValue in
                    onQueryChange(newValue)
                }
                .onSubmit {
                    if NSEvent.modifierFlags.contains(.shift) {
                        onFindPrevious()
                    } else {
                        onFindNext()
                    }
                }
                .accessibilityIdentifier("findBarTextField")

            if !counterLabel.isEmpty {
                Text(counterLabel)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(totalCount == 0 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("findBarCounter")
            }

            Divider()
                .frame(height: 14)

            Button(action: onFindPrevious) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(totalCount == 0)
            .help("Previous Match (⇧⌘G)")
            .accessibilityIdentifier("findBarPreviousButton")

            Button(action: onFindNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(totalCount == 0)
            .help("Next Match (⌘G)")
            .accessibilityIdentifier("findBarNextButton")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Close Find Bar (Esc)")
            .accessibilityIdentifier("findBarCloseButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlassPill(interactive: true)
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .onAppear {
            isSearchFocused = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("findBarOverlay")
    }
}

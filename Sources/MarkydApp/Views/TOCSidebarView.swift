import MarkydCore
import SwiftUI

/// Collapsible, filterable Table of Contents outline pane with H1-H6 hierarchy,
/// collapsible parent sections, and active scroll-spy highlight pill.
@MainActor
public struct TOCSidebarView: View {
    public let items: [TOCItem]
    public let activeHeadingID: String?
    public let onSelectHeading: (String) -> Void

    @State private var filterText: String = ""
    @State private var collapsedIDs: Set<String> = []

    public init(
        items: [TOCItem],
        activeHeadingID: String?,
        onSelectHeading: @escaping (String) -> Void
    ) {
        self.items = items
        self.activeHeadingID = activeHeadingID
        self.onSelectHeading = onSelectHeading
    }

    private struct DisplayRow: Identifiable {
        let item: TOCItem
        let hasChildren: Bool
        let isCollapsed: Bool
        var id: String { item.id }
    }

    private var baseLevel: Int {
        items.map(\.level).min() ?? 1
    }

    private var visibleRows: [DisplayRow] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return items
                .filter { $0.title.localizedCaseInsensitiveContains(query) }
                .map { DisplayRow(item: $0, hasChildren: false, isCollapsed: false) }
        }

        var rows: [DisplayRow] = []
        var collapsedUntilLevel: Int?

        for index in items.indices {
            let item = items[index]
            if let limit = collapsedUntilLevel {
                if item.level > limit {
                    continue
                } else {
                    collapsedUntilLevel = nil
                }
            }

            let hasChildren = (index + 1 < items.count) && (items[index + 1].level > item.level)
            let isCollapsed = hasChildren && collapsedIDs.contains(item.id)
            rows.append(DisplayRow(item: item, hasChildren: hasChildren, isCollapsed: isCollapsed))

            if isCollapsed {
                collapsedUntilLevel = item.level
            }
        }
        return rows
    }

    public var body: some View {
        VStack(spacing: 8) {
            filterField

            if items.isEmpty {
                emptyState(
                    icon: "list.bullet.indent",
                    title: "No Headings",
                    subtitle: "Headings from Markdown documents appear here."
                )
            } else if visibleRows.isEmpty {
                emptyState(
                    icon: "magnifyingglass",
                    title: "No Matching Headings",
                    subtitle: "Try a different outline filter."
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(visibleRows) { row in
                                tocRowView(row)
                                    .id(row.id)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                    .onChange(of: activeHeadingID) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("tocSidebarView")
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Filter outline…", text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .accessibilityIdentifier("tocFilterField")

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

    @ViewBuilder
    private func tocRowView(_ row: DisplayRow) -> some View {
        let isActive = row.item.id == activeHeadingID
        let indent = CGFloat(max(0, row.item.level - baseLevel)) * 12

        HStack(spacing: 4) {
            if row.hasChildren {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        if collapsedIDs.contains(row.item.id) {
                            collapsedIDs.remove(row.item.id)
                        } else {
                            collapsedIDs.insert(row.item.id)
                        }
                    }
                } label: {
                    Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer()
                    .frame(width: 16)
            }

            Button {
                onSelectHeading(row.item.id)
            } label: {
                HStack(spacing: 6) {
                    Text(row.item.title)
                        .font(.system(
                            size: row.item.level <= 2 ? 12.5 : 11.5,
                            weight: isActive ? .semibold : (row.item.level == 1 ? .semibold : .regular)
                        ))
                        .foregroundStyle(isActive ? AnyShapeStyle(.primary) : (row.item.level <= 2 ? AnyShapeStyle(Color.primary.opacity(0.88)) : AnyShapeStyle(.secondary)))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, indent)
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.75)
                    )
            }
        }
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
}

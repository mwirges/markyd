import AppKit
import MarkydCore
import SwiftUI

/// Translucent Liquid Glass landing surface shown when a window has no active document tabs.
@MainActor
public struct WelcomeGlassView: View {
    public let recentURLs: [URL]
    public let cliStatus: CLIInstallStatus
    public let isDropTargeted: Bool
    public let onOpenFile: () -> Void
    public let onOpenFolder: () -> Void
    public let onOpenRecent: (URL) -> Void
    public let onClearRecents: () -> Void
    public let onInstallCLI: () -> Void

    public init(
        recentURLs: [URL],
        cliStatus: CLIInstallStatus,
        isDropTargeted: Bool,
        onOpenFile: @escaping () -> Void,
        onOpenFolder: @escaping () -> Void,
        onOpenRecent: @escaping (URL) -> Void,
        onClearRecents: @escaping () -> Void,
        onInstallCLI: @escaping () -> Void
    ) {
        self.recentURLs = recentURLs
        self.cliStatus = cliStatus
        self.isDropTargeted = isDropTargeted
        self.onOpenFile = onOpenFile
        self.onOpenFolder = onOpenFolder
        self.onOpenRecent = onOpenRecent
        self.onClearRecents = onClearRecents
        self.onInstallCLI = onInstallCLI
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(spacing: 20) {
                heroHeader
                actionButtons
                dropZoneBanner
                if !recentURLs.isEmpty {
                    recentFilesSection
                }
                cliStatusPill
            }
            .padding(28)
            .frame(maxWidth: 560)
            .liquidGlassSurface(cornerRadius: 24)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.white.opacity(0.18),
                        lineWidth: isDropTargeted ? 2 : 0.75
                    )
            )
            .shadow(color: .black.opacity(0.16), radius: 24, y: 8)

            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("welcomeGlassView")
    }

    private var heroHeader: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)

            Text("Markyd")
                .font(.system(size: 26, weight: .bold, design: .rounded))

            Text("Markdown, MultiMarkdown & Mermaid in Liquid Glass")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button(action: onOpenFile) {
                Label("Open File…", systemImage: "doc.text")
                    .font(.system(size: 13, weight: .medium))
                    .frame(minWidth: 132)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("welcomeOpenFileButton")

            Button(action: onOpenFolder) {
                Label("Open Folder…", systemImage: "folder")
                    .font(.system(size: 13, weight: .medium))
                    .frame(minWidth: 132)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("welcomeOpenFolderButton")
        }
    }

    private var dropZoneBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "square.and.arrow.down")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            Text(isDropTargeted
                 ? "Release to open in Markyd"
                 : "Drop .md, .mmd files or a workspace folder anywhere")
                .font(.system(size: 12))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                )
        )
    }

    private var recentFilesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear", action: onClearRecents)
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 3) {
                ForEach(recentURLs.prefix(6), id: \.self) { url in
                    Button {
                        onOpenRecent(url)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: iconName(for: url))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(abbreviatedPath(url.deletingLastPathComponent()))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.035))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var cliStatusPill: some View {
        HStack(spacing: 8) {
            switch cliStatus {
            case .installed(let symlinkPath, _):
                Image(systemName: "checkmark.terminal.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 12))
                Text("CLI installed at \(abbreviatedPath(URL(fileURLWithPath: symlinkPath)))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

            case .installedElsewhere(let symlinkPath, _, _):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 12))
                Text("CLI symlink at \(abbreviatedPath(URL(fileURLWithPath: symlinkPath))) points elsewhere")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Update CLI", action: onInstallCLI)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

            case .notInstalled:
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                Text("Open files or pipe stdin from Terminal with `markyd`")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Install CLI…", action: onInstallCLI)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

            case .missingBundledBinary:
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                Text("CLI binary unavailable in current bundle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.045)))
    }

    private func iconName(for url: URL) -> String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return "folder.fill"
        }
        switch url.pathExtension.lowercased() {
        case "mmd":
            return "point.3.connected.trianglepath.dotted"
        case "csv", "tsv":
            return "tablecells"
        default:
            return "doc.text"
        }
    }

    private func abbreviatedPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

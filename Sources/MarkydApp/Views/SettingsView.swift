import AppKit
import MarkydCore
import SwiftUI

/// Application Settings window with General, Appearance & Glass, Privacy & Rendering,
/// and Command Line Tool tabs.
@MainActor
public struct SettingsView: View {
    @Bindable public var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            appearanceTab
                .tabItem {
                    Label("Glass & Theme", systemImage: "paintpalette")
                }

            renderingTab
                .tabItem {
                    Label("Rendering", systemImage: "doc.richtext")
                }

            cliTab
                .tabItem {
                    Label("Command Line", systemImage: "terminal")
                }
        }
        .frame(width: 520, height: 390)
        .onAppear {
            appState.refreshCLIStatus()
        }
        .accessibilityIdentifier("settingsView")
    }

    // MARK: - General

    private var generalTab: some View {
        Form {
            Section("Files & Live Reload") {
                Toggle("Automatically reload files when modified on disk", isOn: optionBinding(\.liveReloadEnabled))
                Text("Watches open files (including atomic editor saves) and preserves scroll position on reload.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Recent Items") {
                HStack {
                    Text("\(appState.recentURLs.count) recent item(s) saved")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Recent History") {
                        appState.clearRecentURLs()
                    }
                    .disabled(appState.recentURLs.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Appearance & Glass

    private var appearanceTab: some View {
        Form {
            Section("Theme Preset") {
                Picker("Theme", selection: optionBinding(\.themeId)) {
                    ForEach(ThemePreset.all) { preset in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: preset.accentHex))
                                .frame(width: 10, height: 10)
                            Text(preset.name)
                        }
                        .tag(preset.id)
                    }
                }

                let selected = ThemePreset.find(appState.renderOptions.themeId)
                Text(selected.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Window & Glass") {
                Picker("Appearance", selection: optionBinding(\.appearance)) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Glass Translucency", selection: optionBinding(\.glassIntensity)) {
                    ForEach(GlassIntensity.allCases, id: \.self) { intensity in
                        Text(intensity.displayName).tag(intensity)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Text Scale")
                    Spacer()
                    Slider(value: optionBinding(\.fontScale), in: 0.75...2.0, step: 0.05)
                        .frame(width: 190)
                    Text("\(Int((appState.renderOptions.fontScale * 100).rounded()))%")
                        .font(.body.monospacedDigit())
                        .frame(width: 46, alignment: .trailing)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Privacy & Rendering

    private var renderingTab: some View {
        Form {
            Section("Privacy") {
                Toggle("Allow Remote HTTPS Images", isOn: optionBinding(\.allowRemoteImages))
                Text("Off by default for 100% offline privacy. Local relative images always load securely via Markyd.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Markdown Extensions") {
                Toggle("Render KaTeX Math ($…$ and $$…$$)", isOn: optionBinding(\.enableMath))
                Toggle("Render GitHub & Obsidian Callouts (> [!NOTE])", isOn: optionBinding(\.enableCallouts))
                Toggle("Show Collapsible YAML / Metadata Card", isOn: optionBinding(\.enableFrontmatterCard))
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Command Line

    private var cliTab: some View {
        Form {
            Section("CLI Symlink Status") {
                cliStatusRow

                HStack {
                    Button(cliInstallButtonTitle) {
                        appState.installCLITool()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBundledCLIMissing)

                    if case .installed = appState.cliInstallStatus {
                        Button("Uninstall", role: .destructive) {
                            appState.uninstallCLITool()
                        }
                    }

                    Spacer()

                    Button("Refresh") {
                        appState.refreshCLIStatus()
                    }
                }

                if let feedback = appState.cliActionFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Usage Examples") {
                VStack(alignment: .leading, spacing: 6) {
                    cliExampleRow("markyd README.md", "Open a Markdown file")
                    cliExampleRow("markyd diagram.mmd", "Render Mermaid or MultiMarkdown")
                    cliExampleRow("git diff | markyd -", "Pipe stdin into a tab")
                    cliExampleRow("markyd --wait notes.md", "Wait until window/tab closes")
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    @ViewBuilder
    private var cliStatusRow: some View {
        switch appState.cliInstallStatus {
        case .installed(let symlinkPath, _):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installed at \(symlinkPath)")
                        .font(.callout.weight(.medium))
                    Text(CLIInstaller.isDestinationInPATH(symlinkPath)
                         ? "~/.local/bin is in your PATH."
                         : "Add ~/.local/bin to your shell PATH to invoke `markyd` anywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .installedElsewhere(let symlinkPath, let currentTarget, _):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Existing entry at \(symlinkPath)")
                        .font(.callout.weight(.medium))
                    Text("Currently points to \(currentTarget)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .notInstalled(let destinationPath):
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not installed")
                        .font(.callout.weight(.medium))
                    Text("Will link \(destinationPath) to the bundled `markyd` binary.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .missingBundledBinary(let expectedPath):
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bundled CLI binary missing")
                        .font(.callout.weight(.medium))
                    Text(expectedPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func cliExampleRow(_ command: String, _ description: String) -> some View {
        HStack {
            Text(command)
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
            Spacer()
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var cliInstallButtonTitle: String {
        switch appState.cliInstallStatus {
        case .installed: "Reinstall Symlink"
        case .installedElsewhere: "Update Symlink"
        case .notInstalled, .missingBundledBinary: "Install CLI Tool…"
        }
    }

    private var isBundledCLIMissing: Bool {
        if case .missingBundledBinary = appState.cliInstallStatus {
            return true
        }
        return false
    }

    private func optionBinding<Value>(_ keyPath: WritableKeyPath<RenderOptions, Value>) -> Binding<Value> {
        Binding(
            get: { appState.renderOptions[keyPath: keyPath] },
            set: { newValue in
                appState.updateRenderOptions { options in
                    options[keyPath: keyPath] = newValue
                }
            }
        )
    }
}

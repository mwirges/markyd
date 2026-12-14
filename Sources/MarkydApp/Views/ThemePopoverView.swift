import MarkydCore
import SwiftUI

/// Live appearance and Liquid Glass theme picker popover.
@MainActor
public struct ThemePopoverView: View {
    @Binding public var options: RenderOptions
    public let onOptionsChanged: () -> Void

    public init(options: Binding<RenderOptions>, onOptionsChanged: @escaping () -> Void) {
        self._options = options
        self.onOptionsChanged = onOptionsChanged
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            Divider()
            appearanceSection
            glassIntensitySection
            fontScaleSection
            readingWidthAndFontSection
            Divider()
            themeGridSection
        }
        .padding(16)
        .frame(width: 316)
        .accessibilityIdentifier("themePopover")
    }

    private var headerSection: some View {
        HStack {
            Label("Glass & Theme", systemImage: "paintpalette")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(ThemePreset.find(options.themeId).name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Appearance")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Picker("Appearance", selection: appearanceBinding) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Text(appearanceLabel(mode)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var glassIntensitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Glass Translucency")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Picker("Glass Translucency", selection: glassIntensityBinding) {
                ForEach(GlassIntensity.allCases, id: \.self) { intensity in
                    Text(intensityLabel(intensity)).tag(intensity)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var fontScaleSection: some View {
        HStack(spacing: 10) {
            Text("Text Size")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 4) {
                Button {
                    options.fontScale = max(0.75, (options.fontScale - 0.05).roundedToTwoDecimals())
                    onOptionsChanged()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    options.fontScale = 1.0
                    onOptionsChanged()
                } label: {
                    Text("\(Int((options.fontScale * 100).rounded()))%")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .frame(width: 44)
                }
                .buttonStyle(.plain)
                .help("Reset Zoom (⌘0)")

                Button {
                    options.fontScale = min(2.0, (options.fontScale + 0.05).roundedToTwoDecimals())
                    onOptionsChanged()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var readingWidthAndFontSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Reading Width")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Reading Width", selection: contentWidthBinding) {
                    ForEach(ContentWidthPreset.allCases, id: \.self) { width in
                        Text(width.displayName).tag(width)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            HStack {
                Text("Body Font")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Body Font", selection: bodyFontBinding) {
                    ForEach(BodyFontPreset.allCases, id: \.self) { font in
                        Text(font.displayName).tag(font)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }
        }
    }

    private var themeGridSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Glass Presets")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(ThemePreset.all) { preset in
                    ThemePresetCard(
                        preset: preset,
                        isSelected: options.themeId == preset.id
                    ) {
                        options.themeId = preset.id
                        onOptionsChanged()
                    }
                }
            }
        }
    }

    private var appearanceBinding: Binding<AppearanceMode> {
        Binding(
            get: { options.appearance },
            set: { newValue in
                options.appearance = newValue
                onOptionsChanged()
            }
        )
    }

    private var glassIntensityBinding: Binding<GlassIntensity> {
        Binding(
            get: { options.glassIntensity },
            set: { newValue in
                options.glassIntensity = newValue
                onOptionsChanged()
            }
        )
    }

    private var contentWidthBinding: Binding<ContentWidthPreset> {
        Binding(
            get: { options.contentWidth },
            set: { newValue in
                options.contentWidth = newValue
                onOptionsChanged()
            }
        )
    }

    private var bodyFontBinding: Binding<BodyFontPreset> {
        Binding(
            get: { options.bodyFont },
            set: { newValue in
                options.bodyFont = newValue
                onOptionsChanged()
            }
        )
    }

    private func appearanceLabel(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    private func intensityLabel(_ intensity: GlassIntensity) -> String {
        switch intensity {
        case .subtle: "Subtle"
        case .balanced: "Balanced"
        case .vivid: "Vivid"
        }
    }
}

@MainActor
private struct ThemePresetCard: View {
    let preset: ThemePreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ZStack {
                        HStack(spacing: 0) {
                            Color(hex: preset.previewLightHex)
                            Color(hex: preset.previewDarkHex)
                        }
                        .frame(width: 28, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(.white.opacity(0.3), lineWidth: 0.75)
                        )

                        Circle()
                            .fill(Color(hex: preset.accentHex))
                            .frame(width: 7, height: 7)
                            .shadow(color: .black.opacity(0.25), radius: 1.5)
                    }

                    Spacer()

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(hex: preset.accentHex))
                    }
                }

                Text(preset.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(preset.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color(hex: preset.accentHex).opacity(0.14) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color(hex: preset.accentHex) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("themePreset_\(preset.id)")
    }
}

private extension Double {
    func roundedToTwoDecimals() -> Double {
        (self * 100).rounded() / 100
    }
}

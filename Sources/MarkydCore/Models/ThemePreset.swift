import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum GlassIntensity: String, Codable, CaseIterable, Sendable {
    case subtle
    case balanced
    case vivid

    public var displayName: String {
        switch self {
        case .subtle: return "Subtle"
        case .balanced: return "Balanced"
        case .vivid: return "Vivid"
        }
    }

    public var cssOpacity: Double {
        switch self {
        case .subtle: return 0.45
        case .balanced: return 0.72
        case .vivid: return 0.90
        }
    }
}

public struct ThemePreset: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let accentHex: String
    public let previewLightHex: String
    public let previewDarkHex: String

    public init(
        id: String,
        name: String,
        subtitle: String,
        accentHex: String,
        previewLightHex: String,
        previewDarkHex: String
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.accentHex = accentHex
        self.previewLightHex = previewLightHex
        self.previewDarkHex = previewDarkHex
    }

    public static let all: [ThemePreset] = [
        ThemePreset(
            id: "liquid-glass",
            name: "Liquid Glass",
            subtitle: "Adaptive macOS Tahoe translucency",
            accentHex: "#0A84FF",
            previewLightHex: "#F5F8FC",
            previewDarkHex: "#141A24"
        ),
        ThemePreset(
            id: "frosted-paper",
            name: "Frosted Paper",
            subtitle: "Warm editorial clarity",
            accentHex: "#B45309",
            previewLightHex: "#FAF7F2",
            previewDarkHex: "#1F1B18"
        ),
        ThemePreset(
            id: "obsidian-frost",
            name: "Obsidian Frost",
            subtitle: "Deep smoked slate with cyan glint",
            accentHex: "#38BDF8",
            previewLightHex: "#EEF2F7",
            previewDarkHex: "#0B1018"
        ),
        ThemePreset(
            id: "nord-glass",
            name: "Nord Glass",
            subtitle: "Arctic frost blues and crisp contrast",
            accentHex: "#88C0D0",
            previewLightHex: "#ECEFF4",
            previewDarkHex: "#2E3440"
        ),
        ThemePreset(
            id: "solarized-mist",
            name: "Solarized Mist",
            subtitle: "Balanced low-fatigue contrast",
            accentHex: "#268BD2",
            previewLightHex: "#FDF6E3",
            previewDarkHex: "#002B36"
        ),
        ThemePreset(
            id: "tokyo-crystal",
            name: "Tokyo Crystal",
            subtitle: "Luminous indigo and violet highlights",
            accentHex: "#7AA2F7",
            previewLightHex: "#F0F2FA",
            previewDarkHex: "#1A1B26"
        )
    ]

    public static func find(_ id: String) -> ThemePreset {
        all.first(where: { $0.id == id }) ?? all[0]
    }
}

import Foundation

public enum BodyFontPreset: String, Codable, CaseIterable, Sendable {
    case systemSans
    case editorialSerif
    case rounded
    case monospace

    public var displayName: String {
        switch self {
        case .systemSans: return "System Sans"
        case .editorialSerif: return "Editorial Serif"
        case .rounded: return "SF Rounded"
        case .monospace: return "Monospace"
        }
    }

    public var cssStack: String {
        switch self {
        case .systemSans:
            return "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", \"Inter\", system-ui, sans-serif"
        case .editorialSerif:
            return "\"New York\", \"Iowan Old Style\", Georgia, Charter, serif"
        case .rounded:
            return "\"SF Pro Rounded\", -apple-system, BlinkMacSystemFont, ui-rounded, system-ui, sans-serif"
        case .monospace:
            return "\"SF Mono\", ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace"
        }
    }
}

public enum CodeFontPreset: String, Codable, CaseIterable, Sendable {
    case sfMono
    case menlo
    case monaco
    case systemMono

    public var displayName: String {
        switch self {
        case .sfMono: return "SF Mono"
        case .menlo: return "Menlo"
        case .monaco: return "Monaco"
        case .systemMono: return "System Mono"
        }
    }

    public var cssStack: String {
        switch self {
        case .sfMono:
            return "\"SF Mono\", ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace"
        case .menlo:
            return "Menlo, \"SF Mono\", ui-monospace, Monaco, Consolas, monospace"
        case .monaco:
            return "Monaco, Menlo, \"SF Mono\", ui-monospace, Consolas, monospace"
        case .systemMono:
            return "ui-monospace, SFMono-Regular, \"SF Mono\", Menlo, monospace"
        }
    }
}

public enum ContentWidthPreset: String, Codable, CaseIterable, Sendable {
    case narrow
    case standard
    case wide
    case full

    public var displayName: String {
        switch self {
        case .narrow: return "Narrow"
        case .standard: return "Standard"
        case .wide: return "Wide"
        case .full: return "Full"
        }
    }

    public var cssMaxWidth: String {
        switch self {
        case .narrow: return "680px"
        case .standard: return "860px"
        case .wide: return "1040px"
        case .full: return "100%"
        }
    }
}

public struct RenderOptions: Codable, Equatable, Sendable {
    public var themeId: String
    public var appearance: AppearanceMode
    public var glassIntensity: GlassIntensity
    public var fontScale: Double
    public var allowRemoteImages: Bool
    public var enableMath: Bool
    public var enableCallouts: Bool
    public var enableFrontmatterCard: Bool
    public var liveReloadEnabled: Bool
    public var preferredEditorApp: String?
    public var bodyFont: BodyFontPreset
    public var codeFont: CodeFontPreset
    public var contentWidth: ContentWidthPreset
    public var lineHeight: Double
    public var customCSSPath: String?
    public var restoreSessionOnLaunch: Bool

    public static let `default` = RenderOptions()

    public init(
        themeId: String = "liquid-glass",
        appearance: AppearanceMode = .system,
        glassIntensity: GlassIntensity = .balanced,
        fontScale: Double = 1.0,
        allowRemoteImages: Bool = true,
        enableMath: Bool = true,
        enableCallouts: Bool = true,
        enableFrontmatterCard: Bool = true,
        liveReloadEnabled: Bool = true,
        preferredEditorApp: String? = nil,
        bodyFont: BodyFontPreset = .systemSans,
        codeFont: CodeFontPreset = .sfMono,
        contentWidth: ContentWidthPreset = .standard,
        lineHeight: Double = 1.68,
        customCSSPath: String? = nil,
        restoreSessionOnLaunch: Bool = true
    ) {
        self.themeId = themeId
        self.appearance = appearance
        self.glassIntensity = glassIntensity
        self.fontScale = fontScale
        self.allowRemoteImages = allowRemoteImages
        self.enableMath = enableMath
        self.enableCallouts = enableCallouts
        self.enableFrontmatterCard = enableFrontmatterCard
        self.liveReloadEnabled = liveReloadEnabled
        self.preferredEditorApp = preferredEditorApp
        self.bodyFont = bodyFont
        self.codeFont = codeFont
        self.contentWidth = contentWidth
        self.lineHeight = lineHeight
        self.customCSSPath = customCSSPath
        self.restoreSessionOnLaunch = restoreSessionOnLaunch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themeId = try container.decodeIfPresent(String.self, forKey: .themeId) ?? "liquid-glass"
        self.appearance = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? .system
        self.glassIntensity = try container.decodeIfPresent(GlassIntensity.self, forKey: .glassIntensity) ?? .balanced
        self.fontScale = try container.decodeIfPresent(Double.self, forKey: .fontScale) ?? 1.0
        self.allowRemoteImages = try container.decodeIfPresent(Bool.self, forKey: .allowRemoteImages) ?? true
        self.enableMath = try container.decodeIfPresent(Bool.self, forKey: .enableMath) ?? true
        self.enableCallouts = try container.decodeIfPresent(Bool.self, forKey: .enableCallouts) ?? true
        self.enableFrontmatterCard = try container.decodeIfPresent(Bool.self, forKey: .enableFrontmatterCard) ?? true
        self.liveReloadEnabled = try container.decodeIfPresent(Bool.self, forKey: .liveReloadEnabled) ?? true
        self.preferredEditorApp = try container.decodeIfPresent(String.self, forKey: .preferredEditorApp)
        self.bodyFont = try container.decodeIfPresent(BodyFontPreset.self, forKey: .bodyFont) ?? .systemSans
        self.codeFont = try container.decodeIfPresent(CodeFontPreset.self, forKey: .codeFont) ?? .sfMono
        self.contentWidth = try container.decodeIfPresent(ContentWidthPreset.self, forKey: .contentWidth) ?? .standard
        self.lineHeight = try container.decodeIfPresent(Double.self, forKey: .lineHeight) ?? 1.68
        self.customCSSPath = try container.decodeIfPresent(String.self, forKey: .customCSSPath)
        self.restoreSessionOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .restoreSessionOnLaunch) ?? true
    }
}

import Foundation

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
        liveReloadEnabled: Bool = true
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
    }
}

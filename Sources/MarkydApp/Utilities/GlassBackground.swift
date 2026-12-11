import AppKit
import MarkydCore
import SwiftUI

// MARK: - Window Configurator

/// Configures the hosting NSWindow for full-bleed macOS 26 Liquid Glass translucency
/// and syncs its NSAppearance and window lifecycle callbacks.
@MainActor
public struct GlassWindowConfigurator: NSViewRepresentable {
    public let appearance: AppearanceMode
    public let windowTitle: String
    public var onWindowAvailable: (@MainActor (NSWindow) -> Void)?

    public init(
        appearance: AppearanceMode,
        windowTitle: String = "Markyd",
        onWindowAvailable: (@MainActor (NSWindow) -> Void)? = nil
    ) {
        self.appearance = appearance
        self.windowTitle = windowTitle
        self.onWindowAvailable = onWindowAvailable
    }

    public func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        view.onAttachToWindow = { window in
            Self.configure(window: window, appearance: appearance, title: windowTitle)
            onWindowAvailable?(window)
        }
        return view
    }

    public func updateNSView(_ nsView: WindowObserverView, context: Context) {
        nsView.onAttachToWindow = { window in
            Self.configure(window: window, appearance: appearance, title: windowTitle)
            onWindowAvailable?(window)
        }
        if let window = nsView.window {
            Self.configure(window: window, appearance: appearance, title: windowTitle)
        }
    }

    private static func configure(window: NSWindow, appearance: AppearanceMode, title: String) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.tabbingMode = .preferred
        window.title = title

        switch appearance {
        case .system:
            window.appearance = nil
        case .light:
            window.appearance = NSAppearance(named: .aqua)
        case .dark:
            window.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
public final class WindowObserverView: NSView {
    var onAttachToWindow: (@MainActor (NSWindow) -> Void)?
    private weak var lastReportedWindow: NSWindow?

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window !== lastReportedWindow else { return }
        lastReportedWindow = window
        onAttachToWindow?(window)
    }
}

// MARK: - Window Backdrop (NSVisualEffectView)

/// Full-bleed translucent NSVisualEffectView behind the window content so desktop
/// wallpaper softly refracts through the document canvas.
@MainActor
public struct WindowVisualEffectBackdrop: NSViewRepresentable {
    public var material: NSVisualEffectView.Material = .underWindowBackground
    public var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    public var state: NSVisualEffectView.State = .followsWindowActiveState

    public init(
        material: NSVisualEffectView.Material = .underWindowBackground,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .followsWindowActiveState
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = false
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Native NSGlassEffectView Wrapper

/// Wraps macOS 26 `NSGlassEffectView` for AppKit-backed glass containers where needed.
@MainActor
public struct NativeGlassEffectView<Content: View>: NSViewRepresentable {
    public let style: NSGlassEffectView.Style
    public let cornerRadius: CGFloat
    public let tintColor: NSColor?
    public let content: Content

    public init(
        style: NSGlassEffectView.Style = .regular,
        cornerRadius: CGFloat = 16,
        tintColor: NSColor? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.style = style
        self.cornerRadius = cornerRadius
        self.tintColor = tintColor
        self.content = content()
    }

    public func makeNSView(context: Context) -> NSGlassEffectView {
        let glassView = NSGlassEffectView()
        glassView.style = style
        glassView.cornerRadius = cornerRadius
        glassView.tintColor = tintColor

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glassView.contentView = hosting
        return glassView
    }

    public func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.style = style
        nsView.cornerRadius = cornerRadius
        nsView.tintColor = tintColor

        if let hosting = nsView.contentView as? NSHostingView<Content> {
            hosting.rootView = content
        } else {
            let hosting = NSHostingView(rootView: content)
            hosting.translatesAutoresizingMaskIntoConstraints = false
            nsView.contentView = hosting
        }
    }
}

// MARK: - SwiftUI Liquid Glass Modifiers

public extension View {
    /// Applies a macOS 26 Liquid Glass capsule pill surface.
    func liquidGlassPill(
        tint: Color? = nil,
        clear: Bool = false,
        interactive: Bool = false
    ) -> some View {
        var glass: Glass = clear ? .clear : .regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive(true)
        }
        return self.glassEffect(glass, in: Capsule())
    }

    /// Applies a macOS 26 Liquid Glass rounded rectangle surface.
    func liquidGlassSurface(
        cornerRadius: CGFloat = 14,
        tint: Color? = nil,
        clear: Bool = false,
        interactive: Bool = false
    ) -> some View {
        var glass: Glass = clear ? .clear : .regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive(true)
        }
        return self.glassEffect(glass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Color Hex Helper

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 3:
            (r, g, b, a) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17, 255)
        case 6:
            (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (120, 140, 180, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

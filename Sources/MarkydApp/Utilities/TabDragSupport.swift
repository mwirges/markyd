import AppKit
import Foundation
import SwiftUI

// MARK: - Pasteboard Type & Payload

public extension NSPasteboard.PasteboardType {
    static let markydTab = NSPasteboard.PasteboardType("com.bitwarehouse.markyd.tab")
}

public struct TabDragPayload: Codable, Equatable, Sendable {
    public let sourceSessionID: UUID
    public let tabID: UUID

    public init(sourceSessionID: UUID, tabID: UUID) {
        self.sourceSessionID = sourceSessionID
        self.tabID = tabID
    }

    public func encodedData() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public static func decode(from pasteboard: NSPasteboard) -> TabDragPayload? {
        guard let data = pasteboard.data(forType: .markydTab) else { return nil }
        return try? JSONDecoder().decode(TabDragPayload.self, from: data)
    }
}

// MARK: - Shared Drag Coordinator

@MainActor
private final class WeakViewBox {
    weak var view: NSView?

    init(view: NSView) {
        self.view = view
    }
}

/// Coordinates active in-app tab drags so drop-destination overlays stay 100% pass-through
/// when idle (preserving normal clicks, scrolling, and Finder `.fileURL` drops).
@Observable
@MainActor
public final class TabDragCoordinator {
    public static let shared = TabDragCoordinator()

    public var activeDrag: TabDragPayload?
    public var didCompleteDrop: Bool = false

    @ObservationIgnored
    private var stripViews: [UUID: WeakViewBox] = [:]

    private init() {}

    public var isDragging: Bool {
        activeDrag != nil
    }

    public func beginDrag(_ payload: TabDragPayload) {
        activeDrag = payload
        didCompleteDrop = false
    }

    public func markDropCompleted() {
        didCompleteDrop = true
    }

    public func endDrag() {
        activeDrag = nil
        didCompleteDrop = false
    }

    public func registerStripView(_ view: NSView, for sessionID: UUID) {
        stripViews[sessionID] = WeakViewBox(view: view)
    }

    public func unregisterStripView(_ view: NSView, for sessionID: UUID) {
        if let existing = stripViews[sessionID], existing.view === view || existing.view == nil {
            stripViews.removeValue(forKey: sessionID)
        }
    }

    public func stripView(for sessionID: UUID) -> NSView? {
        stripViews[sessionID]?.view
    }

    public func stripScreenRect(for sessionID: UUID) -> NSRect? {
        guard let view = stripViews[sessionID]?.view,
              let window = view.window,
              !view.isHiddenOrHasHiddenAncestor,
              view.bounds.width > 0,
              view.bounds.height > 0 else {
            return nil
        }
        let inWindow = view.convert(view.bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}

// MARK: - Tab Drag Source (NSDraggingSource)

@MainActor
public struct TabDragSourceOverlay: NSViewRepresentable {
    public let sessionID: UUID
    public let tabID: UUID
    public let title: String
    public let symbolName: String
    public let isSelected: Bool
    public let onClick: @MainActor () -> Void
    public let onTearOff: @MainActor (NSPoint) -> Void

    public init(
        sessionID: UUID,
        tabID: UUID,
        title: String,
        symbolName: String,
        isSelected: Bool,
        onClick: @escaping @MainActor () -> Void,
        onTearOff: @escaping @MainActor (NSPoint) -> Void
    ) {
        self.sessionID = sessionID
        self.tabID = tabID
        self.title = title
        self.symbolName = symbolName
        self.isSelected = isSelected
        self.onClick = onClick
        self.onTearOff = onTearOff
    }

    public func makeNSView(context: Context) -> TabDragSourceNSView {
        let view = TabDragSourceNSView()
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: TabDragSourceNSView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: TabDragSourceNSView) {
        view.sessionID = sessionID
        view.tabID = tabID
        view.tabTitle = title
        view.symbolName = symbolName
        view.isSelectedTab = isSelected
        view.onClick = onClick
        view.onTearOff = onTearOff
    }
}

@MainActor
public final class TabDragSourceNSView: NSView, NSDraggingSource {
    public var sessionID: UUID = UUID()
    public var tabID: UUID = UUID()
    public var tabTitle: String = ""
    public var symbolName: String = "doc.text"
    public var isSelectedTab: Bool = false
    public var onClick: (@MainActor () -> Void)?
    public var onTearOff: (@MainActor (NSPoint) -> Void)?

    private var dragSourceWindowFrame: NSRect?
    private var dragSourceBandScreenRect: NSRect?
    private var didCancelWithEscape: Bool = false
    private var escapeKeyMonitor: Any?

    public override var isOpaque: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        // Let secondary-click and Control-click pass straight through to SwiftUI's native `.contextMenu`.
        if let event = NSApp.currentEvent {
            if event.type == .rightMouseDown
                || event.type == .rightMouseUp
                || event.type == .otherMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                return nil
            }
        }
        return super.hitTest(point)
    }

    public override func rightMouseDown(with event: NSEvent) {
        nextResponder?.rightMouseDown(with: event)
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            nextResponder?.mouseDown(with: event)
            return
        }

        guard let window else {
            onClick?()
            return
        }

        let startPointInWindow = event.locationInWindow
        let dragThreshold: CGFloat = 5.0

        while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            switch nextEvent.type {
            case .leftMouseDragged:
                let current = nextEvent.locationInWindow
                let distance = hypot(current.x - startPointInWindow.x, current.y - startPointInWindow.y)
                if distance >= dragThreshold {
                    startTabDrag(with: event)
                    return
                }
            case .leftMouseUp:
                let localPoint = convert(nextEvent.locationInWindow, from: nil)
                if bounds.insetBy(dx: -4, dy: -4).contains(localPoint) {
                    onClick?()
                }
                return
            default:
                break
            }
        }
    }

    private func startTabDrag(with mouseDownEvent: NSEvent) {
        guard let window else { return }

        let payload = TabDragPayload(sourceSessionID: sessionID, tabID: tabID)
        guard let encodedData = payload.encodedData() else { return }

        dragSourceWindowFrame = window.frame
        if let stripRect = TabDragCoordinator.shared.stripScreenRect(for: sessionID) {
            dragSourceBandScreenRect = stripRect
        } else {
            let selfInWindow = convert(bounds, to: nil)
            dragSourceBandScreenRect = window.convertToScreen(selfInWindow)
        }

        didCancelWithEscape = false
        installEscapeMonitor()
        TabDragCoordinator.shared.beginDrag(payload)

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setData(encodedData, forType: .markydTab)

        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let dragImage = Self.makeDragPillImage(
            title: tabTitle,
            symbolName: symbolName,
            isSelected: isSelectedTab,
            isDark: isDark
        )

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let localDown = convert(mouseDownEvent.locationInWindow, from: nil)
        let imageSize = dragImage.size
        let draggingFrame = NSRect(
            x: localDown.x - imageSize.width * 0.5,
            y: localDown.y - imageSize.height * 0.5,
            width: imageSize.width,
            height: imageSize.height
        )
        draggingItem.setDraggingFrame(draggingFrame, contents: dragImage)

        let draggingSession = beginDraggingSession(with: [draggingItem], event: mouseDownEvent, source: self)
        draggingSession.animatesToStartingPositionsOnCancelOrFail = false
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.didCancelWithEscape = true
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = escapeKeyMonitor {
            NSEvent.removeMonitor(monitor)
            escapeKeyMonitor = nil
        }
    }

    // MARK: NSDraggingSource

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .move
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        removeEscapeMonitor()

        let completedDrop = TabDragCoordinator.shared.didCompleteDrop
        let cancelledByEscape = didCancelWithEscape
            || (NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.keyCode == 53)
            || ((NSEvent.pressedMouseButtons & 1) != 0)

        let savedWindowFrame = dragSourceWindowFrame
        let savedBandRect = dragSourceBandScreenRect

        dragSourceWindowFrame = nil
        dragSourceBandScreenRect = nil
        didCancelWithEscape = false
        TabDragCoordinator.shared.endDrag()

        guard operation.isEmpty, !completedDrop, !cancelledByEscape else { return }

        let releasePoint = NSEvent.mouseLocation
        let isOutsideSourceWindow = savedWindowFrame.map { !$0.contains(releasePoint) } ?? true

        let verticalDistanceFromBand: CGFloat
        if let band = savedBandRect {
            if releasePoint.y < band.minY {
                verticalDistanceFromBand = band.minY - releasePoint.y
            } else if releasePoint.y > band.maxY {
                verticalDistanceFromBand = releasePoint.y - band.maxY
            } else {
                verticalDistanceFromBand = 0
            }
        } else {
            verticalDistanceFromBand = 0
        }

        guard isOutsideSourceWindow || verticalDistanceFromBand > 36 else { return }
        onTearOff?(releasePoint)
    }

    // MARK: Drag Image Rendering

    private static func makeDragPillImage(
        title: String,
        symbolName: String,
        isSelected: Bool,
        isDark: Bool
    ) -> NSImage {
        let displayTitle = title.isEmpty ? "Document" : title
        let font = NSFont.systemFont(ofSize: 11.5, weight: isSelected ? .semibold : .medium)
        let measureAttributes: [NSAttributedString.Key: Any] = [.font: font]
        let measuredTextWidth = ceil((displayTitle as NSString).size(withAttributes: measureAttributes).width)

        let horizontalPadding: CGFloat = 12
        let iconWidth: CGFloat = 13
        let iconSpacing: CGFloat = 6
        let pillWidth = min(max(measuredTextWidth + iconWidth + iconSpacing + horizontalPadding * 2, 92), 230)
        let pillHeight: CGFloat = 28
        let inset: CGFloat = 4
        let canvasSize = NSSize(width: pillWidth + inset * 2, height: pillHeight + inset * 2)

        return NSImage(size: canvasSize, flipped: true) { _ in
            let pillRect = NSRect(x: inset, y: inset, width: pillWidth, height: pillHeight)
            let pillPath = NSBezierPath(
                roundedRect: pillRect,
                xRadius: pillHeight * 0.5,
                yRadius: pillHeight * 0.5
            )

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -1.5)
            shadow.shadowBlurRadius = 4
            shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.20)
            shadow.set()

            let baseFill: NSColor
            if isSelected {
                let surface = isDark
                    ? NSColor(calibratedWhite: 0.17, alpha: 0.90)
                    : NSColor(calibratedWhite: 0.97, alpha: 0.92)
                baseFill = surface.blended(withFraction: 0.22, of: NSColor.controlAccentColor) ?? surface
            } else {
                baseFill = isDark
                    ? NSColor(calibratedWhite: 0.16, alpha: 0.88)
                    : NSColor(calibratedWhite: 0.97, alpha: 0.90)
            }
            baseFill.setFill()
            pillPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            let borderColor: NSColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.55)
                : (isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.14))
            borderColor.setStroke()
            pillPath.lineWidth = 1.0
            pillPath.stroke()

            let iconColor: NSColor = isSelected
                ? NSColor.controlAccentColor
                : (isDark ? NSColor.white.withAlphaComponent(0.72) : NSColor.black.withAlphaComponent(0.60))
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)) {
                let tinted = Self.tintedImage(symbol, color: iconColor)
                let symbolSize = tinted.size
                let iconOrigin = NSPoint(
                    x: pillRect.minX + horizontalPadding + (iconWidth - symbolSize.width) * 0.5,
                    y: pillRect.midY - symbolSize.height * 0.5
                )
                tinted.draw(in: NSRect(origin: iconOrigin, size: symbolSize))
            }

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let textColor: NSColor = isDark
                ? NSColor.white.withAlphaComponent(0.94)
                : NSColor.black.withAlphaComponent(0.88)
            let textAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
            let textHeight = ceil(font.ascender - font.descender)
            let textX = pillRect.minX + horizontalPadding + iconWidth + iconSpacing
            let textRect = NSRect(
                x: textX,
                y: pillRect.midY - textHeight * 0.5 - 0.5,
                width: max(12, pillRect.maxX - horizontalPadding - textX),
                height: textHeight + 2
            )
            (displayTitle as NSString).draw(in: textRect, withAttributes: textAttributes)
            return true
        }
    }

    private static func tintedImage(_ image: NSImage, color: NSColor) -> NSImage {
        let size = image.size
        return NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

// MARK: - Tab Strip Drop Destination (Reorder & Cross-Window Slot Insertion)

@MainActor
public struct TabStripDropOverlay: NSViewRepresentable {
    public let sessionID: UUID
    public let orderedTabIDs: [UUID]
    public let tabFrames: [UUID: CGRect]
    public let onInsertionIndexChanged: @MainActor (Int?) -> Void
    public let onDropTab: @MainActor (TabDragPayload, Int) -> Bool

    public init(
        sessionID: UUID,
        orderedTabIDs: [UUID],
        tabFrames: [UUID: CGRect],
        onInsertionIndexChanged: @escaping @MainActor (Int?) -> Void,
        onDropTab: @escaping @MainActor (TabDragPayload, Int) -> Bool
    ) {
        self.sessionID = sessionID
        self.orderedTabIDs = orderedTabIDs
        self.tabFrames = tabFrames
        self.onInsertionIndexChanged = onInsertionIndexChanged
        self.onDropTab = onDropTab
    }

    public func makeNSView(context: Context) -> TabStripDropNSView {
        let view = TabStripDropNSView()
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: TabStripDropNSView, context: Context) {
        configure(nsView)
    }

    public static func dismantleNSView(_ nsView: TabStripDropNSView, coordinator: ()) {
        TabDragCoordinator.shared.unregisterStripView(nsView, for: nsView.sessionID)
    }

    private func configure(_ view: TabStripDropNSView) {
        view.updateSessionID(sessionID)
        view.orderedTabIDs = orderedTabIDs
        view.tabFrames = tabFrames
        view.onInsertionIndexChanged = onInsertionIndexChanged
        view.onDropTab = onDropTab
    }
}

@MainActor
public final class TabStripDropNSView: NSView {
    public private(set) var sessionID: UUID = UUID()
    public var orderedTabIDs: [UUID] = []
    public var tabFrames: [UUID: CGRect] = [:]
    public var onInsertionIndexChanged: (@MainActor (Int?) -> Void)?
    public var onDropTab: (@MainActor (TabDragPayload, Int) -> Bool)?

    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.markydTab])
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func updateSessionID(_ newID: UUID) {
        if sessionID != newID {
            TabDragCoordinator.shared.unregisterStripView(self, for: sessionID)
            sessionID = newID
        }
        if window != nil {
            TabDragCoordinator.shared.registerStripView(self, for: sessionID)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            TabDragCoordinator.shared.registerStripView(self, for: sessionID)
        } else {
            TabDragCoordinator.shared.unregisterStripView(self, for: sessionID)
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard TabDragCoordinator.shared.isDragging else {
            return nil
        }
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    // MARK: NSDraggingDestination

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        handleDragUpdate(sender)
    }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        handleDragUpdate(sender)
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onInsertionIndexChanged?(nil)
    }

    public override func draggingEnded(_ sender: any NSDraggingInfo) {
        onInsertionIndexChanged?(nil)
    }

    public override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        TabDragPayload.decode(from: sender.draggingPasteboard) != nil
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onInsertionIndexChanged?(nil)
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard) else {
            return false
        }
        let localPoint = convert(sender.draggingLocation, from: nil)
        let insertionIndex = computeInsertionIndex(forLocalX: localPoint.x)
        let handled = onDropTab?(payload, insertionIndex) ?? false
        if handled {
            TabDragCoordinator.shared.markDropCompleted()
        }
        return handled
    }

    private func handleDragUpdate(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard) else {
            onInsertionIndexChanged?(nil)
            return []
        }

        let localPoint = convert(sender.draggingLocation, from: nil)
        let insertionIndex = computeInsertionIndex(forLocalX: localPoint.x)

        if payload.sourceSessionID == sessionID,
           let sourceIndex = orderedTabIDs.firstIndex(of: payload.tabID),
           insertionIndex == sourceIndex || insertionIndex == sourceIndex + 1 {
            // Hovering next to the tab's own original slot: still accept the drop as a clean no-op
            // without displaying a redundant insertion bar.
            onInsertionIndexChanged?(nil)
        } else {
            onInsertionIndexChanged?(insertionIndex)
        }
        return .move
    }

    private func computeInsertionIndex(forLocalX x: CGFloat) -> Int {
        for (index, tabID) in orderedTabIDs.enumerated() {
            guard let frame = tabFrames[tabID] else { continue }
            if x < frame.midX {
                return index
            }
        }
        return orderedTabIDs.count
    }
}

// MARK: - Window-Level Tab Drop Destination (Cross-Window Drop Target)

@MainActor
public struct TabWindowDropOverlay: NSViewRepresentable {
    public let sessionID: UUID
    public let onDropTargetChanged: @MainActor (Bool) -> Void
    public let onDropTab: @MainActor (TabDragPayload) -> Bool

    public init(
        sessionID: UUID,
        onDropTargetChanged: @escaping @MainActor (Bool) -> Void,
        onDropTab: @escaping @MainActor (TabDragPayload) -> Bool
    ) {
        self.sessionID = sessionID
        self.onDropTargetChanged = onDropTargetChanged
        self.onDropTab = onDropTab
    }

    public func makeNSView(context: Context) -> TabWindowDropOverlayNSView {
        let view = TabWindowDropOverlayNSView()
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: TabWindowDropOverlayNSView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: TabWindowDropOverlayNSView) {
        view.sessionID = sessionID
        view.onDropTargetChanged = onDropTargetChanged
        view.onDropTab = onDropTab
    }
}

@MainActor
public final class TabWindowDropOverlayNSView: NSView {
    public var sessionID: UUID = UUID()
    public var onDropTargetChanged: (@MainActor (Bool) -> Void)?
    public var onDropTab: (@MainActor (TabDragPayload) -> Bool)?

    public override var isOpaque: Bool { false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.markydTab])
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let activeDrag = TabDragCoordinator.shared.activeDrag,
              activeDrag.sourceSessionID != sessionID,
              let window else {
            return nil
        }

        let localPoint = convert(point, from: superview)
        guard bounds.contains(localPoint) else { return nil }

        // Yield to the window's tab strip drop view when hovering over it so exact slot insertion works.
        if let stripView = TabDragCoordinator.shared.stripView(for: sessionID),
           stripView.window === window,
           !stripView.isHiddenOrHasHiddenAncestor {
            let pointInStrip = stripView.convert(localPoint, from: self)
            if stripView.bounds.contains(pointInStrip) {
                return nil
            }
        }

        return self
    }

    // MARK: NSDraggingDestination

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard),
              payload.sourceSessionID != sessionID else {
            onDropTargetChanged?(false)
            return []
        }
        onDropTargetChanged?(true)
        return .move
    }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard),
              payload.sourceSessionID != sessionID else {
            onDropTargetChanged?(false)
            return []
        }
        onDropTargetChanged?(true)
        return .move
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDropTargetChanged?(false)
    }

    public override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDropTargetChanged?(false)
    }

    public override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard) else {
            return false
        }
        return payload.sourceSessionID != sessionID
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTargetChanged?(false)
        guard let payload = TabDragPayload.decode(from: sender.draggingPasteboard),
              payload.sourceSessionID != sessionID else {
            return false
        }
        let handled = onDropTab?(payload) ?? false
        if handled {
            TabDragCoordinator.shared.markDropCompleted()
        }
        return handled
    }
}

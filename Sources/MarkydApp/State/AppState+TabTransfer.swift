import AppKit
import Foundation

@MainActor
public extension AppState {
    /// Moves a tab within the same window (reordering) or across two existing Markyd windows.
    ///
    /// When `sourceSessionID == targetSessionID`, `insertionIndex` is treated as a pre-removal
    /// insertion gap (`0 ... tabs.count`). When transferring across windows, `insertionIndex`
    /// specifies the target slot (or appends when `nil`), brings the target window to front,
    /// and cleanly closes the source window if it now has no tabs and no open workspace folder.
    @discardableResult
    func moveTab(
        tabID: UUID,
        from sourceSessionID: UUID,
        to targetSessionID: UUID,
        at insertionIndex: Int? = nil
    ) -> Bool {
        guard let source = windows.first(where: { $0.id == sourceSessionID }),
              let target = windows.first(where: { $0.id == targetSessionID }) else {
            return false
        }

        if source.id == target.id {
            guard let insertionIndex,
                  let sourceIndex = source.tabs.firstIndex(where: { $0.id == tabID }) else {
                return false
            }

            let clampedGap = max(0, min(insertionIndex, source.tabs.count))
            if clampedGap == sourceIndex || clampedGap == sourceIndex + 1 {
                return true
            }

            let destinationIndex = clampedGap > sourceIndex ? clampedGap - 1 : clampedGap
            source.reorderTab(tabID, toIndex: destinationIndex)
            return true
        }

        guard let detached = source.detachTab(tabID) else {
            return false
        }

        target.attachExistingTab(detached, at: insertionIndex, activate: true)
        noteFocusedWindow(target)
        target.hostWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if source.tabs.isEmpty && source.workspaceRoots.isEmpty {
            if TabDragCoordinator.shared.isDragging {
                Task { @MainActor [weak source] in
                    guard let source, source.tabs.isEmpty, source.workspaceRoots.isEmpty else { return }
                    source.hostWindow?.close()
                }
            } else {
                source.hostWindow?.close()
            }
        }

        return true
    }

    /// Detaches a live tab from `sourceSessionID` into a brand-new Markyd window, preserving
    /// its `WKWebView`, scroll position, navigation history, annotations, and raw-source state.
    ///
    /// Returns `nil` when the source window has only 1 tab and no open workspace folder so
    /// tearing out a sole tab never spawns an identical duplicate window.
    @discardableResult
    func detachTabToNewWindow(
        tabID: UUID,
        from sourceSessionID: UUID,
        at screenPoint: NSPoint? = nil
    ) -> WindowSessionState? {
        guard let source = windows.first(where: { $0.id == sourceSessionID }),
              source.tabs.contains(where: { $0.id == tabID }),
              source.canDetachTabToNewWindow else {
            return nil
        }

        guard let detached = source.detachTab(tabID) else {
            return nil
        }

        let newSession = openManagedWindow()
        newSession.attachExistingTab(detached, at: nil, activate: true)

        if let window = newSession.hostWindow {
            if let screenPoint {
                positionWindow(window, nearTopLeftScreenPoint: screenPoint)
            } else {
                window.center()
            }
            window.makeKeyAndOrderFront(nil)
        }

        noteFocusedWindow(newSession)
        NSApp.activate(ignoringOtherApps: true)
        return newSession
    }

    private func positionWindow(_ window: NSWindow, nearTopLeftScreenPoint screenPoint: NSPoint) {
        let frame = window.frame
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        // Position top-left near the drop point so the cursor lands comfortably near the window's top bar.
        var originX = screenPoint.x - 100
        var originY = screenPoint.y - frame.height + 28

        if let visible = targetScreen?.visibleFrame {
            let maxOriginX = max(visible.minX, visible.maxX - frame.width)
            let maxOriginY = max(visible.minY, visible.maxY - frame.height)
            originX = min(max(originX, visible.minX), maxOriginX)
            originY = min(max(originY, visible.minY), maxOriginY)
        }

        window.setFrameOrigin(NSPoint(x: originX.rounded(), y: originY.rounded()))
    }
}

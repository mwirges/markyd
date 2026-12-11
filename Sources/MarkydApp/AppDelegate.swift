import AppKit
import MarkydCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        AppState.shared.refreshCLIStatus()
        if AppState.shared.windows.isEmpty {
            AppState.shared.openManagedWindow()
        } else if let activeWindow = AppState.shared.activeWindowSession?.hostWindow {
            activeWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && AppState.shared.windows.isEmpty {
            AppState.shared.openManagedWindow()
            return false
        }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        AppState.shared.handleOpenURLs(urls)
    }

    public func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        AppState.shared.handleOpenURLs([URL(fileURLWithPath: filename)])
        return true
    }

    public func application(_ sender: NSApplication, openFiles filenames: [String]) {
        AppState.shared.handleOpenURLs(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationWillTerminate(_ notification: Notification) {
        for session in AppState.shared.windows {
            session.cleanupAll()
        }
    }
}

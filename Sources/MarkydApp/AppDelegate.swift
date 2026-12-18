import AppKit
import MarkydCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        AppState.shared.refreshCLIStatus()

        let args = ProcessInfo.processInfo.arguments
        var launchOpenURLs: [URL] = []
        var index = 1
        while index < args.count {
            if args[index] == "--open", index + 1 < args.count {
                launchOpenURLs.append(URL(fileURLWithPath: args[index + 1]))
                index += 2
            } else {
                index += 1
            }
        }
        if !launchOpenURLs.isEmpty {
            AppState.shared.handleOpenURLs(launchOpenURLs)
        } else if AppState.shared.renderOptions.restoreSessionOnLaunch {
            _ = AppState.shared.restorePreviousSessionIfAvailable()
        }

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
        AppState.shared.saveSessionNow()
        for session in AppState.shared.windows {
            session.cleanupAll()
        }
    }
}

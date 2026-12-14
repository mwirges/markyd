import AppKit
import Darwin
import Foundation
import MarkydCore

private func printUsage() {
    let themes = ThemePreset.all.map(\.id).joined(separator: ", ")
    let text = """
    markyd - Open Markdown, Mermaid, MultiMarkdown, and CSV/TSV files in Markyd

    USAGE:
      markyd [options] [path...]
      markyd - [options]
      <command> | markyd [options]

    ARGUMENTS:
      path                 One or more files or directories to open (use '-' for stdin)

    OPTIONS:
      -t, --theme <id>     Theme preset (\(themes))
      -m, --mode <mode>    Override render mode (markdown, mermaid, multimarkdown, tabular)
      -n, --new-window     Open in a new Markyd window
      -w, --wait           Wait until the opened tab/window is closed
          --install [dest] Install symlink to ~/.local/bin/markyd (or custom path)
      -v, --version        Show version information
      -h, --help           Show this help message
    """
    print(text)
}

private func appVersionString() -> String {
    if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
       !version.isEmpty {
        return version
    }
    let execURL = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
        .resolvingSymlinksInPath()
    let contentsURL = execURL.deletingLastPathComponent().deletingLastPathComponent()
    let plistURL = contentsURL.appendingPathComponent("Info.plist")
    if let plist = NSDictionary(contentsOf: plistURL),
       let version = plist["CFBundleShortVersionString"] as? String,
       !version.isEmpty {
        return version
    }
    return "1.0.0"
}

private func enclosingAppBundleURL() -> URL? {
    let execURL = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
        .resolvingSymlinksInPath()
    let maybeAppURL = execURL
        .deletingLastPathComponent() // MacOS
        .deletingLastPathComponent() // Contents
        .deletingLastPathComponent() // Markyd.app
    if maybeAppURL.pathExtension == "app",
       FileManager.default.fileExists(atPath: maybeAppURL.path) {
        return maybeAppURL
    }
    return nil
}

private func openURLInMarkyd(_ url: URL) -> Bool {
    if NSWorkspace.shared.open(url) {
        return true
    }

    // Fallback to /usr/bin/open (preferring the enclosing Markyd.app bundle if known).
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    if let appURL = enclosingAppBundleURL() {
        process.arguments = ["-a", appURL.path, url.absoluteString]
    } else {
        process.arguments = [url.absoluteString]
    }

    do {
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    } catch {
        return false
    }
}

private func waitForSentinel(at path: String, cleanupPaths: [String]) {
    let fm = FileManager.default
    let deadlineCheckInterval: TimeInterval = 0.1

    while !fm.fileExists(atPath: path) {
        Thread.sleep(forTimeInterval: deadlineCheckInterval)
    }

    for cleanupPath in cleanupPaths {
        try? fm.removeItem(atPath: cleanupPath)
    }
}

private func runCLI() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    let hasPipedStdin = isatty(STDIN_FILENO) == 0
    let action = CLIProtocol.parseArguments(args, hasPipedStdin: hasPipedStdin)

    switch action {
    case .showHelp:
        printUsage()
        return 0

    case .showVersion:
        print("markyd \(appVersionString())")
        return 0

    case .install(let destination):
        do {
            let installedPath = try CLIInstaller.install(to: destination)
            print("Installed markyd CLI symlink at \(installedPath)")
            if !CLIInstaller.isDestinationInPATH(installedPath) {
                let dir = URL(fileURLWithPath: installedPath).deletingLastPathComponent().path
                print("Note: \(dir) is not currently in your PATH.")
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("markyd: \(error.localizedDescription)\n".utf8))
            return 1
        }

    case .error(let message):
        FileHandle.standardError.write(Data("markyd: \(message)\n".utf8))
        FileHandle.standardError.write(Data("Run 'markyd --help' for usage.\n".utf8))
        return 2

    case .open(let request):
        let fm = FileManager.default
        var cleanupPaths: [String] = []

        if let stdinBufferPath = request.stdinBufferPath {
            let stdinData = FileHandle.standardInput.readDataToEndOfFile()
            let stdinURL = URL(fileURLWithPath: stdinBufferPath)
            do {
                try fm.createDirectory(
                    at: stdinURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try stdinData.write(to: stdinURL, options: .atomic)
                cleanupPaths.append(stdinBufferPath)
            } catch {
                FileHandle.standardError.write(
                    Data("markyd: failed to buffer stdin: \(error.localizedDescription)\n".utf8)
                )
                return 1
            }
        }

        let openURL: URL
        do {
            openURL = try CLIProtocol.writeRequest(request)
        } catch {
            FileHandle.standardError.write(
                Data("markyd: failed to write IPC request: \(error.localizedDescription)\n".utf8)
            )
            return 1
        }

        guard openURLInMarkyd(openURL) else {
            FileHandle.standardError.write(
                Data("markyd: failed to launch Markyd for \(openURL.absoluteString)\n".utf8)
            )
            return 1
        }

        if let sentinelPath = request.waitSentinelPath {
            cleanupPaths.append(sentinelPath)
            waitForSentinel(at: sentinelPath, cleanupPaths: cleanupPaths)
        }

        return 0
    }
}

exit(runCLI())

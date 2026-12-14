import Foundation

public struct CLIRequest: Codable, Sendable, Equatable {
    public let id: UUID
    public var paths: [String]
    public var stdinBufferPath: String?
    public var stdinTitle: String?
    public var themeId: String?
    public var mode: DocumentKind?
    public var newWindow: Bool
    public var waitSentinelPath: String?

    public init(
        id: UUID = UUID(),
        paths: [String] = [],
        stdinBufferPath: String? = nil,
        stdinTitle: String? = nil,
        themeId: String? = nil,
        mode: DocumentKind? = nil,
        newWindow: Bool = false,
        waitSentinelPath: String? = nil
    ) {
        self.id = id
        self.paths = paths
        self.stdinBufferPath = stdinBufferPath
        self.stdinTitle = stdinTitle
        self.themeId = themeId
        self.mode = mode
        self.newWindow = newWindow
        self.waitSentinelPath = waitSentinelPath
    }
}

public enum ParsedCLIAction: Equatable, Sendable {
    case open(CLIRequest)
    case install(destination: String?)
    case showHelp
    case showVersion
    case error(String)
}

public enum CLIProtocol {
    public static let urlScheme = "markyd"

    public static var cachesBaseDirectoryURL: URL {
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        return cachesRoot.appendingPathComponent("com.bitwarehouse.markyd", isDirectory: true)
    }

    public static var ipcDirectoryURL: URL {
        cachesBaseDirectoryURL.appendingPathComponent("ipc", isDirectory: true)
    }

    public static var stdinDirectoryURL: URL {
        cachesBaseDirectoryURL.appendingPathComponent("stdin", isDirectory: true)
    }

    public static func parseArguments(_ args: [String], hasPipedStdin: Bool) -> ParsedCLIAction {
        var paths: [String] = []
        var themeId: String?
        var mode: DocumentKind?
        var newWindow = false
        var waitRequested = false
        var readStdinExplicit = false
        var endOfOptions = false

        var index = 0
        while index < args.count {
            let arg = args[index]

            if endOfOptions {
                paths.append(resolvePath(arg))
                index += 1
                continue
            }

            if arg == "--" {
                endOfOptions = true
                index += 1
                continue
            }

            if arg == "-" {
                readStdinExplicit = true
                index += 1
                continue
            }

            switch arg {
            case "--help", "-h":
                return .showHelp
            case "--version", "-v":
                return .showVersion
            case "--install":
                let nextIndex = index + 1
                if nextIndex < args.count, !args[nextIndex].hasPrefix("-") {
                    return .install(destination: args[nextIndex])
                }
                return .install(destination: nil)
            case "--new-window", "-n":
                newWindow = true
                index += 1
            case "--wait", "-w":
                waitRequested = true
                index += 1
            case "--theme", "-t":
                let nextIndex = index + 1
                guard nextIndex < args.count else {
                    return .error("Missing value for \(arg)")
                }
                themeId = args[nextIndex]
                index += 2
            case "--mode", "-m":
                let nextIndex = index + 1
                guard nextIndex < args.count else {
                    return .error("Missing value for \(arg)")
                }
                guard let parsedMode = parseDocumentMode(args[nextIndex]) else {
                    return .error("Invalid mode '\(args[nextIndex])'. Expected markdown, mermaid, multimarkdown, or tabular.")
                }
                mode = parsedMode
                index += 2
            default:
                if arg.hasPrefix("--theme=") {
                    let value = String(arg.dropFirst("--theme=".count))
                    guard !value.isEmpty else {
                        return .error("Missing value for --theme")
                    }
                    themeId = value
                    index += 1
                } else if arg.hasPrefix("--mode=") {
                    let value = String(arg.dropFirst("--mode=".count))
                    guard let parsedMode = parseDocumentMode(value) else {
                        return .error("Invalid mode '\(value)'. Expected markdown, mermaid, multimarkdown, or tabular.")
                    }
                    mode = parsedMode
                    index += 1
                } else if arg.hasPrefix("--install=") {
                    let dest = String(arg.dropFirst("--install=".count))
                    return .install(destination: dest.isEmpty ? nil : dest)
                } else if arg.hasPrefix("-") {
                    return .error("Unknown option: \(arg)")
                } else {
                    paths.append(resolvePath(arg))
                    index += 1
                }
            }
        }

        let shouldReadStdin = readStdinExplicit || (paths.isEmpty && hasPipedStdin)
        let requestID = UUID()

        var stdinBufferPath: String?
        var stdinTitle: String?
        if shouldReadStdin {
            stdinBufferPath = stdinDirectoryURL.appendingPathComponent("\(requestID.uuidString).md").path
            stdinTitle = "stdin"
        }

        let waitSentinelPath: String? = waitRequested
            ? ipcDirectoryURL.appendingPathComponent("\(requestID.uuidString).wait").path
            : nil

        let request = CLIRequest(
            id: requestID,
            paths: paths,
            stdinBufferPath: stdinBufferPath,
            stdinTitle: stdinTitle,
            themeId: themeId,
            mode: mode,
            newWindow: newWindow,
            waitSentinelPath: waitSentinelPath
        )
        return .open(request)
    }

    public static func writeRequest(_ req: CLIRequest) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: ipcDirectoryURL, withIntermediateDirectories: true)

        let fileURL = ipcDirectoryURL.appendingPathComponent("\(req.id.uuidString).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(req)
        try data.write(to: fileURL, options: .atomic)

        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "req", value: req.id.uuidString)]
        return components.url!
    }

    public static func readAndConsumeRequest(id: String) -> CLIRequest? {
        guard let uuid = UUID(uuidString: id) else {
            return nil
        }

        let fileURL = ipcDirectoryURL.appendingPathComponent("\(uuid.uuidString).json")
        guard let data = try? Data(contentsOf: fileURL),
              let request = try? JSONDecoder().decode(CLIRequest.self, from: data) else {
            return nil
        }

        try? FileManager.default.removeItem(at: fileURL)
        return request
    }

    public static func signalWaitComplete(sentinelPath: String?) {
        guard let sentinelPath, !sentinelPath.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: ipcDirectoryURL, withIntermediateDirectories: true)

        let resolvedIPC = ipcDirectoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let ipcRootPath = resolvedIPC.path.hasSuffix("/") ? resolvedIPC.path : resolvedIPC.path + "/"

        let rawURL = URL(fileURLWithPath: sentinelPath).standardizedFileURL
        let resolvedSentinel: URL
        if (try? fm.attributesOfItem(atPath: rawURL.path)) != nil {
            resolvedSentinel = rawURL.resolvingSymlinksInPath()
        } else {
            let resolvedParent = rawURL.deletingLastPathComponent().resolvingSymlinksInPath()
            resolvedSentinel = resolvedParent.appendingPathComponent(rawURL.lastPathComponent)
        }

        guard resolvedSentinel.path.hasPrefix(ipcRootPath),
              resolvedSentinel.pathExtension == "wait" else {
            return
        }

        try? Data().write(to: resolvedSentinel, options: .atomic)
    }

    private static func parseDocumentMode(_ raw: String) -> DocumentKind? {
        switch raw.lowercased() {
        case "markdown", "md":
            return .markdown
        case "mermaid", "mmd":
            return .mermaid
        case "multimarkdown", "multi-markdown":
            return .multiMarkdown
        case "csv", "tsv", "tabular":
            return .tabular
        default:
            return nil
        }
    }

    private static func resolvePath(_ raw: String) -> String {
        if raw.hasPrefix("/") {
            return URL(fileURLWithPath: raw).standardizedFileURL.path
        }
        let expanded = (raw as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return cwd.appendingPathComponent(raw).standardizedFileURL.path
    }
}

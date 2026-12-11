import Foundation

public enum CLIInstallStatus: Equatable, Sendable {
    case installed(symlinkPath: String, targetPath: String)
    case installedElsewhere(symlinkPath: String, currentTarget: String, expectedTarget: String)
    case notInstalled(destinationPath: String)
    case missingBundledBinary(expectedPath: String)
}

public enum CLIInstallerError: Error, LocalizedError, Sendable {
    case bundledBinaryNotFound(String)
    case destinationIsDirectory(String)
    case existingRegularFile(String)
    case installationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .bundledBinaryNotFound(let path):
            return "Bundled markyd CLI binary was not found at \(path)."
        case .destinationIsDirectory(let path):
            return "Cannot install CLI symlink because \(path) is a directory."
        case .existingRegularFile(let path):
            return "A regular file already exists at \(path). Remove it first to install the markyd symlink."
        case .installationFailed(let reason):
            return "Failed to install markyd CLI: \(reason)"
        }
    }
}

public enum CLIInstaller {
    public static let bundledCLIRelativePath = "Contents/MacOS/markyd-cli"

    public static var defaultInstallPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/markyd")
            .path
    }

    public static func bundledCLIURL(bundle: Bundle = .main) -> URL? {
        let appBinary = bundle.bundleURL
            .appendingPathComponent(bundledCLIRelativePath)
            .standardizedFileURL
        if FileManager.default.isExecutableFile(atPath: appBinary.path) {
            return appBinary
        }

        if let executableURL = bundle.executableURL?.standardizedFileURL,
           ["markyd-cli", "markyd"].contains(executableURL.lastPathComponent),
           FileManager.default.isExecutableFile(atPath: executableURL.path) {
            return executableURL
        }

        return nil
    }

    public static func status(
        destinationPath: String = defaultInstallPath,
        bundle: Bundle = .main
    ) -> CLIInstallStatus {
        let expandedDest = expandPath(destinationPath)
        guard let binaryURL = bundledCLIURL(bundle: bundle) else {
            let expected = bundle.bundleURL.appendingPathComponent(bundledCLIRelativePath).path
            return .missingBundledBinary(expectedPath: expected)
        }

        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: expandedDest) else {
            return .notInstalled(destinationPath: expandedDest)
        }

        let fileType = attributes[.type] as? FileAttributeType
        if fileType == .typeSymbolicLink,
           let target = try? fm.destinationOfSymbolicLink(atPath: expandedDest) {
            let resolvedTarget = URL(
                fileURLWithPath: target,
                relativeTo: URL(fileURLWithPath: expandedDest).deletingLastPathComponent()
            ).standardizedFileURL.path

            if resolvedTarget == binaryURL.path {
                return .installed(symlinkPath: expandedDest, targetPath: binaryURL.path)
            } else {
                return .installedElsewhere(
                    symlinkPath: expandedDest,
                    currentTarget: resolvedTarget,
                    expectedTarget: binaryURL.path
                )
            }
        }

        return .installedElsewhere(
            symlinkPath: expandedDest,
            currentTarget: expandedDest,
            expectedTarget: binaryURL.path
        )
    }

    public static func isDestinationInPATH(
        _ destinationPath: String = defaultInstallPath,
        pathEnv: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> Bool {
        guard let pathEnv else { return false }
        let destDir = URL(fileURLWithPath: expandPath(destinationPath))
            .deletingLastPathComponent()
            .standardizedFileURL
            .path

        let entries = pathEnv.split(separator: ":").map { entry -> String in
            let expanded = (String(entry) as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        return entries.contains(destDir)
    }

    @discardableResult
    public static func install(
        to destinationPath: String? = nil,
        bundle: Bundle = .main
    ) throws -> String {
        let targetPath = expandPath(destinationPath ?? defaultInstallPath)
        guard let binaryURL = bundledCLIURL(bundle: bundle) else {
            let expected = bundle.bundleURL.appendingPathComponent(bundledCLIRelativePath).path
            throw CLIInstallerError.bundledBinaryNotFound(expected)
        }

        let destURL = URL(fileURLWithPath: targetPath).standardizedFileURL
        let parentDir = destURL.deletingLastPathComponent()
        let fm = FileManager.default

        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

            if let attributes = try? fm.attributesOfItem(atPath: destURL.path) {
                let type = attributes[.type] as? FileAttributeType
                if type == .typeDirectory {
                    throw CLIInstallerError.destinationIsDirectory(destURL.path)
                } else if type == .typeSymbolicLink {
                    try fm.removeItem(at: destURL)
                } else {
                    throw CLIInstallerError.existingRegularFile(destURL.path)
                }
            }

            try fm.createSymbolicLink(atPath: destURL.path, withDestinationPath: binaryURL.path)
            return destURL.path
        } catch let error as CLIInstallerError {
            throw error
        } catch {
            throw CLIInstallerError.installationFailed(error.localizedDescription)
        }
    }

    public static func uninstall(at destinationPath: String = defaultInstallPath) throws {
        let targetPath = expandPath(destinationPath)
        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: targetPath) else {
            return
        }
        if (attributes[.type] as? FileAttributeType) == .typeSymbolicLink {
            try fm.removeItem(atPath: targetPath)
        }
    }

    private static func expandPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

import Foundation
import XCTest
@testable import MarkydCore

final class CLIProtocolAndThemeTests: XCTestCase {
    func testParseArgumentsFilesDirsAndFlags() {
        let action = CLIProtocol.parseArguments(
            ["--theme", "nord-glass", "--mode", "mermaid", "-n", "-w", "README.md", "docs/"],
            hasPipedStdin: false
        )

        guard case .open(let req) = action else {
            XCTFail("Expected .open action")
            return
        }

        XCTAssertEqual(req.themeId, "nord-glass")
        XCTAssertEqual(req.mode, .mermaid)
        XCTAssertTrue(req.newWindow)
        XCTAssertNotNil(req.waitSentinelPath)
        XCTAssertNil(req.stdinBufferPath)
        XCTAssertEqual(req.paths.count, 2)
        XCTAssertTrue(req.paths[0].hasSuffix("/README.md"))
        XCTAssertTrue(req.paths[1].hasSuffix("/docs"))
    }

    func testParseArgumentsExplicitAndPipedStdin() {
        let explicitAction = CLIProtocol.parseArguments(["-"], hasPipedStdin: false)
        guard case .open(let explicitReq) = explicitAction else {
            XCTFail("Expected .open for '-'")
            return
        }
        XCTAssertNotNil(explicitReq.stdinBufferPath)
        XCTAssertEqual(explicitReq.stdinTitle, "stdin")

        let pipedAction = CLIProtocol.parseArguments(["--theme=tokyo-crystal"], hasPipedStdin: true)
        guard case .open(let pipedReq) = pipedAction else {
            XCTFail("Expected .open for piped stdin")
            return
        }
        XCTAssertEqual(pipedReq.themeId, "tokyo-crystal")
        XCTAssertNotNil(pipedReq.stdinBufferPath)
        XCTAssertTrue(pipedReq.paths.isEmpty)
    }

    func testParseArgumentsMetaCommandsAndErrors() {
        XCTAssertEqual(CLIProtocol.parseArguments(["--help"], hasPipedStdin: false), .showHelp)
        XCTAssertEqual(CLIProtocol.parseArguments(["-v"], hasPipedStdin: false), .showVersion)
        XCTAssertEqual(CLIProtocol.parseArguments(["--install"], hasPipedStdin: false), .install(destination: nil))
        XCTAssertEqual(
            CLIProtocol.parseArguments(["--install", "/tmp/bin/markyd"], hasPipedStdin: false),
            .install(destination: "/tmp/bin/markyd")
        )

        if case .error = CLIProtocol.parseArguments(["--unknown-flag"], hasPipedStdin: false) {
            // Expected
        } else {
            XCTFail("Expected .error for unknown flag")
        }

        if case .error = CLIProtocol.parseArguments(["--mode", "invalid"], hasPipedStdin: false) {
            // Expected
        } else {
            XCTFail("Expected .error for invalid mode")
        }
    }

    func testIPCWriteReadConsumeAndWaitSentinel() throws {
        let reqID = UUID()
        let sentinelURL = CLIProtocol.ipcDirectoryURL
            .appendingPathComponent("markyd-sentinel-\(reqID.uuidString).wait")
        defer { try? FileManager.default.removeItem(at: sentinelURL) }

        let request = CLIRequest(
            id: reqID,
            paths: ["/tmp/example.md"],
            themeId: "obsidian-frost",
            mode: .multiMarkdown,
            newWindow: true,
            waitSentinelPath: sentinelURL.path
        )

        let openURL = try CLIProtocol.writeRequest(request)
        XCTAssertEqual(openURL.scheme, "markyd")
        XCTAssertEqual(openURL.host, "open")

        let components = URLComponents(url: openURL, resolvingAgainstBaseURL: false)
        let queryID = components?.queryItems?.first(where: { $0.name == "req" })?.value
        XCTAssertEqual(queryID, reqID.uuidString)

        let consumed = CLIProtocol.readAndConsumeRequest(id: reqID.uuidString)
        XCTAssertEqual(consumed, request)
        // Second read must return nil since it was consumed.
        XCTAssertNil(CLIProtocol.readAndConsumeRequest(id: reqID.uuidString))

        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinelURL.path))
        CLIProtocol.signalWaitComplete(sentinelPath: sentinelURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelURL.path))
    }

    func testSignalWaitCompleteRejectsOutsideIPCDirectoryAndNonWaitExtension() throws {
        let reqID = UUID()
        let outsideWait = FileManager.default.temporaryDirectory
            .appendingPathComponent("outside-\(reqID.uuidString).wait")
        let traversalWait = CLIProtocol.ipcDirectoryURL
            .appendingPathComponent("../traversal-\(reqID.uuidString).wait")
        let wrongExtInsideIPC = CLIProtocol.ipcDirectoryURL
            .appendingPathComponent("bad-\(reqID.uuidString).txt")

        defer {
            try? FileManager.default.removeItem(at: outsideWait)
            try? FileManager.default.removeItem(at: traversalWait)
            try? FileManager.default.removeItem(at: wrongExtInsideIPC)
        }

        CLIProtocol.signalWaitComplete(sentinelPath: outsideWait.path)
        CLIProtocol.signalWaitComplete(sentinelPath: traversalWait.path)
        CLIProtocol.signalWaitComplete(sentinelPath: wrongExtInsideIPC.path)

        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideWait.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: traversalWait.standardizedFileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: wrongExtInsideIPC.path))
    }

    func testThemePresetCompletenessAndRenderOptions() throws {
        let expectedIDs = [
            "liquid-glass",
            "frosted-paper",
            "obsidian-frost",
            "nord-glass",
            "solarized-mist",
            "tokyo-crystal"
        ]
        XCTAssertEqual(ThemePreset.all.map(\.id), expectedIDs)
        XCTAssertEqual(Set(ThemePreset.all.map(\.id)).count, 6)
        XCTAssertEqual(ThemePreset.find("nord-glass").id, "nord-glass")
        XCTAssertEqual(ThemePreset.find("nonexistent").id, "liquid-glass")

        XCTAssertEqual(GlassIntensity.subtle.cssOpacity, 0.45, accuracy: 0.001)
        XCTAssertEqual(GlassIntensity.balanced.cssOpacity, 0.72, accuracy: 0.001)
        XCTAssertEqual(GlassIntensity.vivid.cssOpacity, 0.90, accuracy: 0.001)

        let options = RenderOptions.default
        XCTAssertTrue(options.allowRemoteImages)
        let encoded = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(RenderOptions.self, from: encoded)
        XCTAssertEqual(decoded, options)

        let emptyDecoded = try JSONDecoder().decode(RenderOptions.self, from: Data("{}".utf8))
        XCTAssertTrue(emptyDecoded.allowRemoteImages)
        XCTAssertEqual(emptyDecoded, options)
    }

    func testWorkspaceNodeScanningAndExtensions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkydWorkspace-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let docsDir = root.appendingPathComponent("docs", isDirectory: true)
        let emptyDir = root.appendingPathComponent("empty", isDirectory: true)
        let gitDir = root.appendingPathComponent(".git", isDirectory: true)
        let nodeModules = root.appendingPathComponent("node_modules", isDirectory: true)

        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)

        let readme = root.appendingPathComponent("README.md")
        let guide = docsDir.appendingPathComponent("guide.mmd")
        try Data("# Root".utf8).write(to: readme)
        try Data("flowchart TD\nA-->B".utf8).write(to: guide)
        try Data("# Ignored".utf8).write(to: gitDir.appendingPathComponent("HEAD.md"))
        try Data("# Ignored".utf8).write(to: nodeModules.appendingPathComponent("pkg.md"))
        try Data("plain text".utf8).write(to: emptyDir.appendingPathComponent("notes.txt"))

        let tree = WorkspaceNode.scanDirectory(root)
        let childNames = (tree.children ?? []).map(\.name)
        XCTAssertEqual(childNames, ["docs", "README.md"])

        let docsNode = tree.children?.first(where: { $0.name == "docs" })
        XCTAssertEqual(docsNode?.children?.map(\.name), ["guide.mmd"])

        let resolver = DefaultWorkspaceWikilinkResolver()
        XCTAssertEqual(
            resolver.resolve(target: "[[guide#Section|My Guide]]", relativeTo: readme, workspaceRoot: root)?.standardizedFileURL.path,
            guide.standardizedFileURL.path
        )

        let slides = SlideDeckParser.parseSlides(from: """
        ---
        title: Demo Deck
        ---
        # Slide One
        Body 1
        ---
        ## Slide Two
        ```markdown
        ---
        ```
        Body 2
        """)
        XCTAssertEqual(slides.title, "Demo Deck")
        XCTAssertEqual(slides.slides.count, 2)
        XCTAssertEqual(slides.slides[0].title, "Slide One")
        XCTAssertEqual(slides.slides[1].title, "Slide Two")
    }

    func testCLIInstallerUsesMarkydCLIBinaryAndSymlinksToMarkyd() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkydCLIInstallTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let mockApp = tempRoot.appendingPathComponent("Markyd.app", isDirectory: true)
        let macOSDir = mockApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "com.bitwarehouse.markyd.test",
            "CFBundleName": "Markyd",
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: mockApp.appendingPathComponent("Contents/Info.plist"))

        let cliBinary = macOSDir.appendingPathComponent("markyd-cli")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: cliBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliBinary.path)

        guard let bundle = Bundle(url: mockApp) else {
            XCTFail("Failed to load mock Bundle")
            return
        }

        let destPath = tempRoot.appendingPathComponent("bin/markyd").path
        XCTAssertEqual(
            CLIInstaller.status(destinationPath: destPath, bundle: bundle),
            .notInstalled(destinationPath: destPath)
        )

        let installedPath = try CLIInstaller.install(to: destPath, bundle: bundle)
        XCTAssertEqual(installedPath, URL(fileURLWithPath: destPath).standardizedFileURL.path)
        XCTAssertEqual(
            CLIInstaller.status(destinationPath: destPath, bundle: bundle),
            .installed(symlinkPath: installedPath, targetPath: cliBinary.standardizedFileURL.path)
        )
    }
}

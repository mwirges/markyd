import Foundation
import XCTest
@testable import MarkydCore

final class Wave2FeatureTests: XCTestCase {
    func testAnnotationRepositoryAddUpdateRemoveAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-annotations-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("annotations.json")
        let repo = AnnotationRepository(fileURL: storeURL)
        let docURL = tempDir.appendingPathComponent("guide.md")

        let a1 = AnnotationAnchor(sourceLine: 14, selectedText: "Liquid Glass", note: "Check opacity")
        let a2 = AnnotationAnchor(sourceLine: 4, selectedText: "Architecture", note: "")

        _ = repo.add(a1, for: docURL)
        let loaded = repo.add(a2, for: docURL)
        XCTAssertEqual(loaded.map(\.sourceLine), [4, 14])
        XCTAssertEqual(repo.allFilesWithAnnotations().map(\.path), [docURL.standardizedFileURL.path])

        let updated = repo.updateNote(id: a2.id, note: "Add diagram link", for: docURL)
        XCTAssertEqual(updated.first(where: { $0.id == a2.id })?.note, "Add diagram link")

        let remaining = repo.remove(id: a1.id, for: docURL)
        XCTAssertEqual(remaining.map(\.id), [a2.id])
    }

    func testSessionPersistenceStoreRoundTripAndReadingPositions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-session-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("session.json")
        let store = SessionPersistenceStore(fileURL: storeURL)

        var positions: [String: Double] = [:]
        SessionPersistenceStore.recordReadingPosition(2, for: "/tmp/top.md", in: &positions)
        XCTAssertNil(positions["/tmp/top.md"])

        SessionPersistenceStore.recordReadingPosition(420.5, for: "/tmp/readme.md", in: &positions)
        XCTAssertEqual(positions["/tmp/readme.md"], 420.5)

        let snapshot = SavedSessionSnapshot(
            windows: [
                SavedWindowState(
                    tabs: [SavedTabState(filePath: "/tmp/readme.md", overrideKind: .multiMarkdown)],
                    activeTabIndex: 0,
                    workspaceRootPath: "/tmp",
                    isSidebarVisible: true,
                    sidebarModeRawValue: "annotations"
                )
            ],
            readingPositions: positions
        )
        store.save(snapshot)

        let reloaded = store.load()
        XCTAssertEqual(reloaded, snapshot)
        XCTAssertEqual(reloaded?.windows.first?.workspaceRootPaths, ["/tmp"])
        XCTAssertEqual(reloaded?.windows.first?.workspaceRootPath, "/tmp")
    }

    func testSavedWindowStateMultiRootRoundTripAndLegacyDecoding() throws {
        let multi = SavedWindowState(
            tabs: [SavedTabState(filePath: "/tmp/a/readme.md")],
            activeTabIndex: 0,
            workspaceRootPaths: ["/tmp/a", "/tmp/b"],
            isSidebarVisible: true,
            sidebarModeRawValue: "files"
        )
        let encoded = try JSONEncoder().encode(multi)
        let decodedMulti = try JSONDecoder().decode(SavedWindowState.self, from: encoded)
        XCTAssertEqual(decodedMulti, multi)
        XCTAssertEqual(decodedMulti.workspaceRootPaths, ["/tmp/a", "/tmp/b"])
        XCTAssertEqual(decodedMulti.workspaceRootPath, "/tmp/a")

        let legacyJSON = """
        {
          "tabs": [{ "filePath": "/tmp/legacy/doc.md" }],
          "activeTabIndex": 0,
          "workspaceRootPath": "/tmp/legacy",
          "isSidebarVisible": true,
          "sidebarModeRawValue": "files"
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(SavedWindowState.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.workspaceRootPaths, ["/tmp/legacy"])
        XCTAssertEqual(decodedLegacy.workspaceRootPath, "/tmp/legacy")
        XCTAssertTrue(decodedLegacy.isSidebarVisible)
        XCTAssertEqual(decodedLegacy.sidebarModeRawValue, "files")
    }

    func testDocumentSourceRevealableFileURL() {
        let fileURL = URL(fileURLWithPath: "/tmp/example.md")
        XCTAssertEqual(DocumentSource.file(fileURL).revealableFileURL, fileURL)

        let stdinURL = URL(fileURLWithPath: "/tmp/stdin-buf.md")
        XCTAssertNil(DocumentSource.stdinBuffer(id: UUID(), title: "stdin", fileURL: stdinURL).revealableFileURL)
    }

    func testUserCSSSanitizerStripsExternalImportsAndURLs() {
        let raw = """
        @import url("https://evil.example/a.css");
        @import 'https://fonts.example/font.css';
        body {
          background-image: url("https://tracker.example/pixel.png");
          list-style-image: url(//evil.example/x.png);
          mask-image: url('file:///etc/passwd');
          width: expression(alert(1));
        }
        h1 { color: #0a84ff; }
        """
        let clean = UserCSSSanitizer.sanitize(raw)
        XCTAssertFalse(clean.contains("@import"))
        XCTAssertFalse(clean.contains("https://"))
        XCTAssertFalse(clean.contains("file:///"))
        XCTAssertFalse(clean.contains("expression("))
        XCTAssertTrue(clean.contains("h1 { color: #0a84ff; }"))
    }

    func testRenderOptionsBackwardCompatibleDecoding() throws {
        let legacyJSON = """
        {
          "themeId": "nord-glass",
          "appearance": "dark",
          "glassIntensity": "vivid",
          "fontScale": 1.15,
          "allowRemoteImages": true,
          "enableMath": true,
          "enableCallouts": false,
          "enableFrontmatterCard": true,
          "liveReloadEnabled": true
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(RenderOptions.self, from: legacyJSON)
        XCTAssertEqual(decoded.themeId, "nord-glass")
        XCTAssertEqual(decoded.bodyFont, .systemSans)
        XCTAssertEqual(decoded.codeFont, .sfMono)
        XCTAssertEqual(decoded.contentWidth, .standard)
        XCTAssertEqual(decoded.lineHeight, 1.68, accuracy: 0.001)
        XCTAssertTrue(decoded.restoreSessionOnLaunch)
        XCTAssertNil(decoded.customCSSPath)
        XCTAssertNil(decoded.preferredEditorApp)
    }

    func testSlideDeckParserStripsSpeakerNotesAndFallsBackToMajorHeadings() {
        let deckWithNotes = SlideDeckParser.parseSlides(from: """
        # Slide 1
        Visible body 1

        <!-- Note: Secret presenter note 1 -->

        ---

        ## Slide 2
        Visible body 2

        ???
        Secret presenter note 2
        """)
        XCTAssertEqual(deckWithNotes.slides.count, 2)
        XCTAssertFalse(deckWithNotes.slides[0].markdown.contains("Secret presenter note 1"))
        XCTAssertEqual(deckWithNotes.slides[0].notes, "Secret presenter note 1")
        XCTAssertFalse(deckWithNotes.slides[1].markdown.contains("???"))
        XCTAssertFalse(deckWithNotes.slides[1].markdown.contains("Secret presenter note 2"))
        XCTAssertEqual(deckWithNotes.slides[1].notes, "Secret presenter note 2")

        // Regular Markdown without --- separators splits on # / ## headings
        let regularDoc = SlideDeckParser.parseSlides(from: """
        Preamble line.

        # Intro
        Intro text.

        ```markdown
        # Not a slide heading inside code fence
        ```

        ## Architecture
        Arch details.

        ### Subheading stays on same slide
        More details.
        """)
        XCTAssertEqual(regularDoc.slides.count, 2)
        XCTAssertEqual(regularDoc.slides[0].title, "Intro")
        XCTAssertTrue(regularDoc.slides[0].markdown.contains("Preamble line."))
        XCTAssertTrue(regularDoc.slides[0].markdown.contains("# Not a slide heading inside code fence"))
        XCTAssertEqual(regularDoc.slides[1].title, "Architecture")
        XCTAssertTrue(regularDoc.slides[1].markdown.contains("### Subheading stays on same slide"))
    }
}

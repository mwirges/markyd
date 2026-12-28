import Foundation
import XCTest
@testable import MarkydCore

final class Wave3FeatureTests: XCTestCase {
    func testDocumentKindDetectsCSVAndTSV() {
        XCTAssertEqual(DocumentKind.detect(url: URL(fileURLWithPath: "/tmp/data.csv"), content: "a,b\n1,2"), .tabular)
        XCTAssertEqual(DocumentKind.detect(url: URL(fileURLWithPath: "/tmp/data.tsv"), content: "a\tb\n1\t2"), .tabular)
    }

    func testTransclusionExpandsImagesSectionsMMDAndProtectsCyclesAndCodeFences() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-transclusion-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let imgURL = tempDir.appendingPathComponent("diagram.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)

        let noteURL = tempDir.appendingPathComponent("SubNote.md")
        try """
        ---
        title: SubNote
        ---

        # Intro
        Intro text.

        # Details
        Detailed content here.

        # Next
        Should not be included.
        """.write(to: noteURL, atomically: true, encoding: .utf8)

        let snippetURL = tempDir.appendingPathComponent("snippet.md")
        try "Shared MultiMarkdown block.\n".write(to: snippetURL, atomically: true, encoding: .utf8)

        let mainURL = tempDir.appendingPathComponent("Main.md")
        let source = """
        ![[diagram.png|320]]

        ![[SubNote#Details]]

        {{snippet.md}}

        ```markdown
        ![[SubNote#Details]]
        {{snippet.md}}
        ```
        """

        let expanded = DocumentTransclusionResolver.expand(
            content: source,
            documentURL: mainURL,
            workspaceRoot: tempDir
        )

        XCTAssertTrue(expanded.contains("<img src=\"diagram.png\" alt=\"diagram.png\" width=\"320\">"))
        XCTAssertTrue(expanded.contains("> [!NOTE] SubNote § Details"))
        XCTAssertTrue(expanded.contains("> Detailed content here."))
        XCTAssertFalse(expanded.contains("Should not be included."))
        XCTAssertTrue(expanded.contains("Shared MultiMarkdown block."))
        // Code fence literal must remain untouched
        XCTAssertTrue(expanded.contains("```markdown\n![[SubNote#Details]]\n{{snippet.md}}\n```"))

        // Cycle protection
        let aURL = tempDir.appendingPathComponent("A.md")
        let bURL = tempDir.appendingPathComponent("B.md")
        try "From A: ![[B]]".write(to: aURL, atomically: true, encoding: .utf8)
        try "From B: ![[A]]".write(to: bURL, atomically: true, encoding: .utf8)

        let cyclic = DocumentTransclusionResolver.expand(
            content: "From A: ![[B]]",
            documentURL: aURL,
            workspaceRoot: tempDir
        )
        XCTAssertTrue(cyclic.contains("From B:"))
        XCTAssertTrue(cyclic.contains("Transclusion skipped"))
    }

    func testWikilinkAndTransclusionAcrossMultipleWorkspaceRoots() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-multi-root-test-\(UUID().uuidString)")
        let rootA = baseDir.appendingPathComponent("folderA")
        let rootB = baseDir.appendingPathComponent("folderB")
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let mainURL = rootA.appendingPathComponent("Main.md")
        let remoteNoteURL = rootB.appendingPathComponent("SharedGuide.md")
        try "Main doc".write(to: mainURL, atomically: true, encoding: .utf8)
        try "# Overview\nContent from folder B.\n".write(to: remoteNoteURL, atomically: true, encoding: .utf8)

        let resolver = DefaultWorkspaceWikilinkResolver()
        let resolved = resolver.resolve(
            target: "[[SharedGuide#Overview]]",
            relativeTo: mainURL,
            workspaceRoots: [rootA, rootB]
        )
        XCTAssertEqual(resolved?.standardizedFileURL, remoteNoteURL.standardizedFileURL)

        let expanded = DocumentTransclusionResolver.expand(
            content: "![[SharedGuide#Overview]]",
            documentURL: mainURL,
            workspaceRoots: [rootA, rootB]
        )
        XCTAssertTrue(expanded.contains("> [!NOTE] SharedGuide § Overview"))
        XCTAssertTrue(expanded.contains("> Content from folder B."))
    }

    func testQuickLookHTMLRendererEscapesHTMLAndRendersModes() {
        let mdHTML = QuickLookHTMLRenderer.render(
            title: "Spec <v1>",
            content: "# Heading\n\nParagraph with **bold** and <script>alert(1)</script>.",
            kind: .markdown
        )
        XCTAssertTrue(mdHTML.contains("<h1>Heading</h1>"))
        XCTAssertTrue(mdHTML.contains("<strong>bold</strong>"))
        XCTAssertFalse(mdHTML.contains("<script>alert(1)</script>"))
        XCTAssertTrue(mdHTML.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))

        let csvHTML = QuickLookHTMLRenderer.render(
            title: "metrics.csv",
            content: "Name,Score\n\"Ada, L.\",99\n",
            kind: .tabular,
            fileExtension: "csv"
        )
        XCTAssertTrue(csvHTML.contains("<th>Name</th><th>Score</th>"))
        XCTAssertTrue(csvHTML.contains("<td>Ada, L.</td><td>99</td>"))

        let mmdHTML = QuickLookHTMLRenderer.render(
            title: "flow.mmd",
            content: "flowchart TD\nA-->B",
            kind: .mermaid
        )
        XCTAssertTrue(mmdHTML.contains("Mermaid Diagram"))
        XCTAssertTrue(mmdHTML.contains("A--&gt;B"))
    }
}

import Foundation
import XCTest
@testable import MarkydCore

final class Wave1FeatureTests: XCTestCase {
    func testNavigationHistoryVisitBackForwardAndBranchTruncate() {
        var history = NavigationHistory()
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertNil(history.current)

        let a = NavigationLocation(url: URL(fileURLWithPath: "/tmp/a.md"))
        let b = NavigationLocation(url: URL(fileURLWithPath: "/tmp/b.md"), fragment: "intro")
        let c = NavigationLocation(url: URL(fileURLWithPath: "/tmp/c.md"))
        let d = NavigationLocation(url: URL(fileURLWithPath: "/tmp/d.md"))

        history.reset(to: a)
        XCTAssertEqual(history.current, a)
        XCTAssertFalse(history.canGoBack)

        history.visit(b)
        history.visit(c)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        XCTAssertEqual(history.goBack(), b)
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        XCTAssertEqual(history.goBack(), a)
        XCTAssertFalse(history.canGoBack)
        XCTAssertEqual(history.goForward(), b)

        // Visiting d from b truncates forward branch c
        history.visit(d)
        XCTAssertEqual(history.current, d)
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.entries, [a, b, d])
    }

    func testWikilinkAndLocalLinkFragmentExtraction() {
        XCTAssertEqual(DefaultWorkspaceWikilinkResolver.extractFragment(from: "[[Guide#Installation]]"), "Installation")
        XCTAssertEqual(DefaultWorkspaceWikilinkResolver.extractFragment(from: "[[Guide#Getting Started|Read more]]"), "Getting Started")
        XCTAssertEqual(DefaultWorkspaceWikilinkResolver.extractFragment(from: "docs/guide.md#api-v2"), "api-v2")
        XCTAssertEqual(DefaultWorkspaceWikilinkResolver.extractFragment(from: "#My%20Heading"), "My Heading")
        XCTAssertNil(DefaultWorkspaceWikilinkResolver.extractFragment(from: "[[Guide]]"))
        XCTAssertNil(DefaultWorkspaceWikilinkResolver.extractFragment(from: "docs/guide.md#"))
    }

    func testStandaloneHTMLBuilderEscapesTitleAndInlinesCSS() {
        let html = StandaloneHTMLBuilder.build(
            title: "Notes <Draft> & \"1\"",
            bodyHTML: "<h1>Hello</h1>",
            css: "body { color: red; }",
            themeId: "liquid-glass",
            appearance: "dark",
            customCSS: "h1 { letter-spacing: 0.02em; }"
        )
        XCTAssertTrue(html.contains("<title>Notes &lt;Draft&gt; &amp; &quot;1&quot;</title>"))
        XCTAssertTrue(html.contains("data-theme=\"liquid-glass\" data-appearance=\"dark\""))
        XCTAssertTrue(html.contains("body { color: red; }"))
        XCTAssertTrue(html.contains("<style id=\"markyd-user-css\">"))
        XCTAssertTrue(html.contains("<h1>Hello</h1>"))
    }

    func testWorkspaceSearchFindsMatchesAcrossSupportedFilesAndSkipsIgnoredDirs() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-search-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subDir = tempRoot.appendingPathComponent("notes")
        let ignoredDir = tempRoot.appendingPathComponent("node_modules")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)

        try "# Welcome\nLiquid Glass rendering pipeline.\n".write(
            to: tempRoot.appendingPathComponent("readme.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Line 1\nSecond liquid glass reference here.\n".write(
            to: subDir.appendingPathComponent("design.markdown"),
            atomically: true,
            encoding: .utf8
        )
        try "Liquid Glass should be ignored.\n".write(
            to: ignoredDir.appendingPathComponent("ignored.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Liquid Glass in txt should be ignored.\n".write(
            to: tempRoot.appendingPathComponent("plain.txt"),
            atomically: true,
            encoding: .utf8
        )

        let matches = WorkspaceSearchService.search(query: "Liquid Glass", in: tempRoot)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches.map(\.relativePath).sorted(), ["notes/design.markdown", "readme.md"])
        XCTAssertEqual(matches.first(where: { $0.relativePath == "readme.md" })?.lineNumber, 2)
    }

    func testWorkspaceSearchAcrossMultipleRootsPrefixesDisambiguatesAndDeduplicates() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("markyd-multi-search-\(UUID().uuidString)")
        let alphaDocs = baseDir.appendingPathComponent("alpha/docs")
        let betaDocs = baseDir.appendingPathComponent("beta/docs")
        let nestedDir = alphaDocs.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: betaDocs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        try "Shared token alpha\n".write(
            to: alphaDocs.appendingPathComponent("a.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Shared token nested\n".write(
            to: nestedDir.appendingPathComponent("n.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Shared token beta\n".write(
            to: betaDocs.appendingPathComponent("b.md"),
            atomically: true,
            encoding: .utf8
        )

        // Pass overlapping nested folder and duplicate basename roots ("docs")
        let matches = WorkspaceSearchService.search(
            query: "Shared token",
            in: [alphaDocs, nestedDir, betaDocs, alphaDocs]
        )

        XCTAssertEqual(matches.count, 3)
        XCTAssertEqual(
            matches.map(\.relativePath).sorted(),
            ["alpha/docs/a.md", "alpha/docs/sub/n.md", "beta/docs/b.md"]
        )
    }
}

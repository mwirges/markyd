import Foundation
import XCTest
@testable import MarkydCore

final class QuickFilePickerCatalogTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkydQuickPickerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testImmediateListingExcludesHiddenAndBuildDirsAndSortsDirsBeforeFiles() throws {
        let docsDir = root.appendingPathComponent("docs", isDirectory: true)
        let alphaDir = root.appendingPathComponent("alpha", isDirectory: true)
        let gitDir = root.appendingPathComponent(".git", isDirectory: true)
        let nodeModules = root.appendingPathComponent("node_modules", isDirectory: true)
        let buildDir = root.appendingPathComponent(".build", isDirectory: true)
        let derivedDir = root.appendingPathComponent("DerivedData", isDirectory: true)

        for dir in [docsDir, alphaDir, gitDir, nodeModules, buildDir, derivedDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try Data("# Readme".utf8).write(to: root.appendingPathComponent("README.md"))
        try Data("flowchart TD\nA-->B".utf8).write(to: root.appendingPathComponent("arch.mmd"))
        try Data("Title: Spec\n\nProse".utf8).write(to: root.appendingPathComponent("spec.mmd"))
        try Data("ignored".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try Data("# Sub".utf8).write(to: docsDir.appendingPathComponent("guide.md"))
        try Data("# Hidden".utf8).write(to: root.appendingPathComponent(".secret.md"))
        try Data("# Git".utf8).write(to: gitDir.appendingPathComponent("config.md"))
        try Data("# Node".utf8).write(to: nodeModules.appendingPathComponent("pkg.md"))

        let entries = QuickFilePickerCatalog.listDirectory(root)
        XCTAssertEqual(entries.map(\.name), ["alpha", "docs", "arch.mmd", "README.md", "spec.mmd"])

        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertEqual(entries[0].childDocumentCount, 0)
        XCTAssertTrue(entries[1].isDirectory)
        XCTAssertEqual(entries[1].childDocumentCount, 1)

        XCTAssertFalse(entries[2].isDirectory)
        XCTAssertEqual(entries[2].documentKind, .mermaid)
        XCTAssertEqual(entries[3].documentKind, .markdown)
        XCTAssertEqual(entries[4].documentKind, .multiMarkdown)
    }

    func testSubdirectoryDrillingAndParentDirectoryNavigation() throws {
        let subDir = root.appendingPathComponent("guides/advanced", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("# Deep".utf8).write(to: subDir.appendingPathComponent("deep.md"))

        let guidesDir = root.appendingPathComponent("guides", isDirectory: true)
        let guidesEntries = QuickFilePickerCatalog.listDirectory(guidesDir)
        XCTAssertEqual(guidesEntries.map(\.name), ["advanced"])
        XCTAssertEqual(guidesEntries.first?.childDocumentCount, 1)

        let drilledEntries = QuickFilePickerCatalog.listDirectory(guidesEntries[0].url)
        XCTAssertEqual(drilledEntries.map(\.name), ["deep.md"])
        XCTAssertEqual(drilledEntries.first?.relativePath, "deep.md")

        XCTAssertEqual(
            QuickFilePickerCatalog.parentDirectory(of: subDir)?.standardizedFileURL.path,
            guidesDir.standardizedFileURL.path
        )
        XCTAssertNil(QuickFilePickerCatalog.parentDirectory(of: URL(fileURLWithPath: "/")))
    }

    func testRecursiveQueryMatchingAndScoringOrder() throws {
        let nestedDir = root.appendingPathComponent("samples/guides", isDirectory: true)
        let hiddenDir = root.appendingPathComponent(".hidden", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        // Prefix match
        try Data("# Architecture".utf8).write(to: nestedDir.appendingPathComponent("architecture.md"))
        // Word-boundary match
        try Data("# System Architecture".utf8).write(to: nestedDir.appendingPathComponent("system-architecture.md"))
        // Fuzzy subsequence match ("arch" in "a_r_c_h.md")
        try Data("# Fuzzy".utf8).write(to: root.appendingPathComponent("a_r_c_h.md"))
        // Excluded hidden file
        try Data("# Hidden".utf8).write(to: hiddenDir.appendingPathComponent("arch-secret.md"))

        let results = QuickFilePickerCatalog.listDirectory(root, query: "arch")
        XCTAssertEqual(
            results.map(\.relativePath),
            [
                "samples/guides/architecture.md",
                "samples/guides/system-architecture.md",
                "a_r_c_h.md"
            ]
        )

        // Query matching immediate subdirectory as well as nested file
        let guideResults = QuickFilePickerCatalog.listDirectory(root, query: "samples")
        XCTAssertEqual(guideResults.first?.name, "samples")
        XCTAssertEqual(guideResults.first?.isDirectory, true)
    }
}

import Foundation
import XCTest
@testable import MarkydCore

final class DocumentKindTests: XCTestCase {
    func testMarkdownExtensionsAlwaysDetectAsMarkdown() {
        let extensions = ["md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdtext"]
        let mermaidLookingContent = "flowchart TD\nA --> B"

        for ext in extensions {
            let url = URL(fileURLWithPath: "/tmp/sample.\(ext)")
            XCTAssertEqual(
                DocumentKind.detect(url: url, content: mermaidLookingContent),
                .markdown,
                "Extension .\(ext) should always detect as .markdown"
            )
        }
    }

    func testAllMermaidHeadersDetectedInMMD() {
        let headers = [
            "graph TD",
            "flowchart LR",
            "sequenceDiagram",
            "classDiagram",
            "stateDiagram",
            "stateDiagram-v2",
            "erDiagram",
            "gantt",
            "pie showData",
            "mindmap",
            "timeline",
            "gitGraph",
            "journey",
            "quadrantChart",
            "requirementDiagram",
            "C4Context",
            "C4Container",
            "C4Component",
            "C4Dynamic",
            "C4Deployment",
            "sankey-beta",
            "xychart-beta",
            "block-beta",
            "packet-beta",
            "kanban",
            "architecture-beta",
            "zenuml",
            "radar-beta"
        ]

        let mmdURL = URL(fileURLWithPath: "/tmp/diagram.mmd")
        for header in headers {
            let content = "\(header)\n  A --> B\n"
            XCTAssertEqual(
                DocumentKind.detect(url: mmdURL, content: content),
                .mermaid,
                "Header '\(header)' should detect as .mermaid"
            )
        }
    }

    func testYAMLFrontmatterAndCommentsBeforeMermaidHeader() {
        let mmdURL = URL(fileURLWithPath: "/tmp/config-diagram.mmd")
        let content = """
        %% Leading Mermaid comment
        ---
        title: System Architecture
        config:
          theme: dark
          look: handDrawn
        ---

        %%{init: {'theme': 'base', 'flowchart': {'curve': 'basis'}}}%%
        %% Another comment
          flowchart TB
            Client --> API
        """
        XCTAssertEqual(DocumentKind.detect(url: mmdURL, content: content), .mermaid)
    }

    func testMultiMarkdownProseInMMDDetectedAsMultiMarkdown() {
        let mmdURL = URL(fileURLWithPath: "/tmp/notes.mmd")
        let mmdWithMetadata = """
        Title: Architecture Notes
        Author: Markyd

        # Overview

        This document describes the flowchart of requests through the system.
        """
        XCTAssertEqual(DocumentKind.detect(url: mmdURL, content: mmdWithMetadata), .multiMarkdown)

        let mmdWithFrontmatterProse = """
        ---
        title: Prose Document
        ---

        # MultiMarkdown Section

        Regular prose with footnotes[^1].

        [^1]: Footnote text.
        """
        XCTAssertEqual(DocumentKind.detect(url: mmdURL, content: mmdWithFrontmatterProse), .multiMarkdown)
    }

    func testStdinWithoutURLDetectsMermaidAndMarkdown() {
        XCTAssertEqual(
            DocumentKind.detect(url: nil, content: "sequenceDiagram\n  Alice->>Bob: Hi"),
            .mermaid
        )
        XCTAssertEqual(
            DocumentKind.detect(url: nil, content: "# Hello World\n\nSome markdown."),
            .markdown
        )
    }
}

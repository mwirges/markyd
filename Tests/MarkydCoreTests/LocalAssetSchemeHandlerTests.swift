import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MarkydCore

final class LocalAssetSchemeHandlerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkydAssetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testResolveLocalPathRelativeAbsoluteAndFileURL() {
        let baseDir = URL(fileURLWithPath: "/Users/tester/docs/sub")

        let dotRel = LocalAssetSchemeHandler.resolveLocalPath("./img.png", baseDirectory: baseDir)
        XCTAssertEqual(dotRel?.path, "/Users/tester/docs/sub/img.png")

        let nestedRel = LocalAssetSchemeHandler.resolveLocalPath("assets/shot%201.png", baseDirectory: baseDir)
        XCTAssertEqual(nestedRel?.path, "/Users/tester/docs/sub/assets/shot 1.png")

        let parentRel = LocalAssetSchemeHandler.resolveLocalPath("../shared/pic.svg", baseDirectory: baseDir)
        XCTAssertEqual(parentRel?.path, "/Users/tester/docs/shared/pic.svg")

        let absPath = LocalAssetSchemeHandler.resolveLocalPath("/tmp/global/banner.png", baseDirectory: baseDir)
        XCTAssertEqual(absPath?.path, "/tmp/global/banner.png")

        let fileScheme = LocalAssetSchemeHandler.resolveLocalPath("file:///tmp/my%20file.png", baseDirectory: nil)
        XCTAssertEqual(fileScheme?.path, "/tmp/my file.png")
    }

    func testResolveLocalPathRejectsInvalidSchemesAndNilBaseRelative() {
        let baseDir = URL(fileURLWithPath: "/Users/tester/docs")

        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("https://example.com/a.png", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("http://example.com/a.png", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("javascript:alert(1)", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("data:image/png;base64,AAA", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("assets/pic.png\0.jpg", baseDirectory: baseDir))
        XCTAssertNil(LocalAssetSchemeHandler.resolveLocalPath("./relative.png", baseDirectory: nil))
    }

    func testBundleTraversalSecurityRejection() throws {
        let bundleDir = tempDir.appendingPathComponent("WebBundle", isDirectory: true)
        let fontsDir = bundleDir.appendingPathComponent("fonts", isDirectory: true)
        let outsideFile = tempDir.appendingPathComponent("secret.txt")
        let insideIndex = bundleDir.appendingPathComponent("index.html")
        let insideFont = fontsDir.appendingPathComponent("KaTeX.woff2")
        let symlinkEscape = bundleDir.appendingPathComponent("escape.txt")

        try FileManager.default.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        try Data("<html></html>".utf8).write(to: insideIndex)
        try Data("font".utf8).write(to: insideFont)
        try Data("secret".utf8).write(to: outsideFile)
        try FileManager.default.createSymbolicLink(at: symlinkEscape, withDestinationURL: outsideFile)

        // Valid bundle files resolve inside webBundleURL.
        let validIndex = URL(string: "markyd-app://bundle/index.html")!
        XCTAssertEqual(
            LocalAssetSchemeHandler.resolveBundleAssetURL(validIndex, webBundleURL: bundleDir)?.path,
            insideIndex.resolvingSymlinksInPath().path
        )

        let validFont = URL(string: "markyd-app://bundle/fonts/KaTeX.woff2")!
        XCTAssertEqual(
            LocalAssetSchemeHandler.resolveBundleAssetURL(validFont, webBundleURL: bundleDir)?.path,
            insideFont.resolvingSymlinksInPath().path
        )

        // Traversal attempts and symlink escapes are strictly rejected.
        let dotDotURL = URL(string: "markyd-app://bundle/../secret.txt")!
        XCTAssertNil(LocalAssetSchemeHandler.resolveBundleAssetURL(dotDotURL, webBundleURL: bundleDir))

        let encodedDotDotURL = URL(string: "markyd-app://bundle/%2e%2e/secret.txt")!
        XCTAssertNil(LocalAssetSchemeHandler.resolveBundleAssetURL(encodedDotDotURL, webBundleURL: bundleDir))

        let symlinkURL = URL(string: "markyd-app://bundle/escape.txt")!
        XCTAssertNil(LocalAssetSchemeHandler.resolveBundleAssetURL(symlinkURL, webBundleURL: bundleDir))

        let wrongHostURL = URL(string: "markyd-app://other/index.html")!
        XCTAssertNil(LocalAssetSchemeHandler.resolveBundleAssetURL(wrongHostURL, webBundleURL: bundleDir))
    }

    func testTIFFTranscodedToPNGInMemory() throws {
        let tiffURL = tempDir.appendingPathComponent("sample.tiff")
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
        let cgImage = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(
            tiffURL as CFURL,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            XCTFail("Failed to prepare test TIFF image")
            return
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let result = try LocalAssetSchemeHandler.loadLocalAssetData(from: tiffURL)
        XCTAssertEqual(result.mimeType, "image/png")
        // Verify PNG magic signature: 89 50 4E 47
        XCTAssertEqual(Array(result.data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testLoadLocalAssetDataRejectsNonImageFilesAndSymlinkExtensionBypass() throws {
        let txtURL = tempDir.appendingPathComponent("notes.txt")
        let envURL = tempDir.appendingPathComponent(".env")
        let noExtURL = tempDir.appendingPathComponent("id_rsa")
        let symlinkPNG = tempDir.appendingPathComponent("sneaky.png")
        let svgURL = tempDir.appendingPathComponent("diagram.svg")

        try Data("hello".utf8).write(to: txtURL)
        try Data("SECRET=123".utf8).write(to: envURL)
        try Data("PRIVATE KEY".utf8).write(to: noExtURL)
        try FileManager.default.createSymbolicLink(at: symlinkPNG, withDestinationURL: envURL)
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8).write(to: svgURL)

        for disallowed in [txtURL, envURL, noExtURL, symlinkPNG] {
            XCTAssertThrowsError(try LocalAssetSchemeHandler.loadLocalAssetData(from: disallowed)) { error in
                XCTAssertEqual((error as? URLError)?.code, .noPermissionsToReadFile)
            }
        }

        let svgResult = try LocalAssetSchemeHandler.loadLocalAssetData(from: svgURL)
        XCTAssertEqual(svgResult.mimeType, "image/svg+xml")
    }
}

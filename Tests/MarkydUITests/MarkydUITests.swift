import XCTest

@MainActor
final class MarkydUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchShowsMainWindowAndMenus() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10), "Expected Markyd main window to appear on launch")

        let menuBar = app.menuBars
        XCTAssertTrue(menuBar.menuBarItems["File"].exists, "Expected File menu in menu bar")
        XCTAssertTrue(menuBar.menuBarItems["View"].exists, "Expected View menu in menu bar")
        XCTAssertTrue(menuBar.menuBarItems["Theme"].exists, "Expected Theme menu in menu bar")

        menuBar.menuBarItems["File"].click()
        XCTAssertTrue(app.menuItems["Quick Open File…"].waitForExistence(timeout: 3), "Expected Quick Open File… in File menu")

        menuBar.menuBarItems["View"].click()
        XCTAssertTrue(app.menuItems["Command Palette…"].waitForExistence(timeout: 3), "Expected Command Palette… in View menu")
    }

    func testColdLaunchOpensDocumentWithoutErrorBanner() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MarkydUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let showcaseURL = repoRoot.appendingPathComponent("Samples/showcase.md")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: showcaseURL.path),
            "Expected sample fixture at \(showcaseURL.path)"
        )

        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "--open", showcaseURL.path]
        app.launch()

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10), "Expected Markyd window to open for --open file")
        XCTAssertEqual(app.windows.count, 1, "Expected exactly 1 window on cold launch with --open")

        // Wait briefly for WKWebView initial load and JS renderDocument bridge completion.
        Thread.sleep(forTimeInterval: 2.0)

        XCTAssertFalse(app.otherElements["errorBanner"].exists, "Expected no error banner on showcase.md render")
        XCTAssertFalse(app.groups["errorBanner"].exists, "Expected no error banner group on showcase.md render")
    }
}

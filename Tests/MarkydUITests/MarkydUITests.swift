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

    func testNewMenusAndWorkspaceSearchOverlay() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10), "Expected Markyd main window on launch")

        let menuBar = app.menuBars
        menuBar.menuBarItems["File"].click()
        XCTAssertTrue(app.menuItems["Print…"].waitForExistence(timeout: 3), "Expected Print… in File menu")
        XCTAssertTrue(app.menuItems["Export"].exists, "Expected Export submenu in File menu")
        XCTAssertTrue(app.menuItems["Open in External Editor"].exists, "Expected Open in External Editor in File menu")

        menuBar.menuBarItems["View"].click()
        XCTAssertTrue(app.menuItems["Toggle Raw Source"].waitForExistence(timeout: 3), "Expected Toggle Raw Source in View menu")
        XCTAssertTrue(app.menuItems["Presentation Mode"].exists, "Expected Presentation Mode in View menu")

        menuBar.menuBarItems["Edit"].click()
        XCTAssertTrue(app.menuItems["Copy Rendered Rich Text"].waitForExistence(timeout: 3), "Expected Copy Rendered Rich Text in Edit menu")
        XCTAssertTrue(app.menuItems["Copy Markdown Source"].exists, "Expected Copy Markdown Source in Edit menu")
        XCTAssertTrue(app.menuItems["Search in Workspace…"].exists, "Expected Search in Workspace… in Edit menu")

        app.menuItems["Search in Workspace…"].click()
        let searchOverlay = app.descendants(matching: .any)["workspaceSearchOverlay"]
        XCTAssertTrue(searchOverlay.waitForExistence(timeout: 3), "Expected workspaceSearchOverlay to appear")

        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertFalse(searchOverlay.waitForExistence(timeout: 1), "Expected workspaceSearchOverlay to dismiss on Escape")
    }

    func testRawSourceAndPresentationModeOnSlidesDemo() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let slidesURL = repoRoot.appendingPathComponent("Samples/slides-demo.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: slidesURL.path))

        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "--open", slidesURL.path]
        app.launch()

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10), "Expected Markyd window for slides-demo.md")
        Thread.sleep(forTimeInterval: 1.5)

        let rawBtn = app.buttons["toolbarRawSourceButton"]
        XCTAssertTrue(rawBtn.waitForExistence(timeout: 5), "Expected toolbarRawSourceButton")
        rawBtn.click()

        let rawView = app.descendants(matching: .any)["rawSourceView"]
        XCTAssertTrue(rawView.waitForExistence(timeout: 3), "Expected rawSourceView when toggled")

        rawBtn.click()

        let presentBtn = app.buttons["toolbarPresentationButton"]
        XCTAssertTrue(presentBtn.waitForExistence(timeout: 3), "Expected toolbarPresentationButton")
        presentBtn.click()

        let stageView = app.descendants(matching: .any)["presentationStageView"]
        XCTAssertTrue(stageView.waitForExistence(timeout: 3), "Expected presentationStageView in Presentation Mode")
        XCTAssertFalse(rawBtn.exists, "Expected document toolbar chrome to be hidden during Presentation Mode")

        let counter = app.staticTexts["presentationSlideCounter"]
        XCTAssertTrue(counter.waitForExistence(timeout: 3), "Expected presentationSlideCounter")
        XCTAssertEqual(counter.value as? String ?? counter.label, "1 / 4")

        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(counter.value as? String ?? counter.label, "2 / 4")

        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(rawBtn.waitForExistence(timeout: 3), "Expected normal document toolbar to return after exiting Presentation Mode")
        XCTAssertFalse(app.descendants(matching: .any)["errorBanner"].exists, "Expected no error banner on slides-demo.md")
    }

    func testCSVAndTransclusionsOpenWithoutErrorBanner() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let csvURL = repoRoot.appendingPathComponent("Samples/metrics.csv")
        let transclusionsURL = repoRoot.appendingPathComponent("Samples/transclusions-demo.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: csvURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: transclusionsURL.path))

        let app = XCUIApplication()
        app.launchArguments = [
            "-ApplePersistenceIgnoreState", "YES",
            "--open", csvURL.path,
            "--open", transclusionsURL.path
        ]
        app.launch()

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10), "Expected Markyd window for CSV and transclusions samples")
        Thread.sleep(forTimeInterval: 2.0)

        XCTAssertFalse(app.otherElements["errorBanner"].exists, "Expected no error banner for CSV/transclusions")
        XCTAssertFalse(app.groups["errorBanner"].exists, "Expected no error banner group for CSV/transclusions")
    }
}

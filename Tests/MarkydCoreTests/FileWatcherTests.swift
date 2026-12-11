import Foundation
import os
import XCTest
@testable import MarkydCore

final class FileWatcherTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkydWatcherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testDirectOverwriteTriggersOnChange() throws {
        let fileURL = tempDir.appendingPathComponent("direct.md")
        try Data("# Initial\n".utf8).write(to: fileURL)

        let expectation = expectation(description: "Direct overwrite detected")
        let countLock = OSAllocatedUnfairLock(initialState: 0)

        let watcher = FileWatcher(url: fileURL, debounceInterval: 0.08) {
            let count = countLock.withLock { state -> Int in
                state += 1
                return state
            }
            if count == 1 {
                expectation.fulfill()
            }
        }
        watcher.start()
        defer { watcher.stop() }

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            try? Data("# Updated Directly\n".utf8).write(to: fileURL, options: [])
        }

        wait(for: [expectation], timeout: 3.0)
    }

    func testAtomicRenameReplaceTriggersOnChangeRepeatedly() throws {
        let fileURL = tempDir.appendingPathComponent("atomic.md")
        try Data("# v1\n".utf8).write(to: fileURL, options: .atomic)

        let firstSave = expectation(description: "First atomic save detected")
        let secondSave = expectation(description: "Second atomic save detected")
        let countLock = OSAllocatedUnfairLock(initialState: 0)

        let watcher = FileWatcher(url: fileURL, debounceInterval: 0.05) {
            let count = countLock.withLock { state -> Int in
                state += 1
                return state
            }
            if count == 1 {
                firstSave.fulfill()
            } else if count == 2 {
                secondSave.fulfill()
            }
        }
        watcher.start()
        defer { watcher.stop() }

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            try? Data("# v2 atomic\n".utf8).write(to: fileURL, options: .atomic)
        }

        wait(for: [firstSave], timeout: 3.0)

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) {
            try? Data("# v3 atomic\n".utf8).write(to: fileURL, options: .atomic)
        }

        wait(for: [secondSave], timeout: 3.0)
    }

    func testSiblingFileChangeDoesNotTriggerOnChange() throws {
        let watchedURL = tempDir.appendingPathComponent("watched.md")
        let siblingURL = tempDir.appendingPathComponent("other.md")
        try Data("# Watched\n".utf8).write(to: watchedURL)

        let triggered = OSAllocatedUnfairLock(initialState: false)
        let watcher = FileWatcher(url: watchedURL, debounceInterval: 0.05) {
            triggered.withLock { $0 = true }
        }
        watcher.start()
        defer { watcher.stop() }

        try Data("# Sibling\n".utf8).write(to: siblingURL, options: .atomic)
        Thread.sleep(forTimeInterval: 0.2)

        XCTAssertFalse(triggered.withLock { $0 })
    }
}

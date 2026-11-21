import AppKit
import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-17 bug hunt (docs/bugfix-review.md).
@MainActor
final class BugHuntRegressionTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // Trigger: a browser or Word writes `report.pdf.crdownload` (or `~$Plan.docx`)
    // into a tracked folder. The temporary name was reported as an item, then the
    // finished file again under its real name.
    func testInProgressDownloadNamesAreNotReported() {
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.crdownload"))
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.download"))
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.part"))
        XCTAssertFalse(TrackedFolders.isSettled("~$Plan.docx"))
        XCTAssertTrue(TrackedFolders.isSettled("report.pdf"))
    }

    func testDownloadThatFinishesUnderItsNameIsReportedOnce() async throws {
        let defaults = TestDefaults.make().defaults
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        defaults.set(true, forKey: "settings.general.trackedFolders")
        defaults.set(folder.path, forKey: SettingsKey.trackedFolderList)
        var received: [URL] = []
        let watcher = TrackedFolders(defaults: defaults, onFiles: { received += $0 })
        defer { watcher.stop() }
        watcher.applySettings()
        for _ in 0..<200 where watcher.watchedPaths.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(watcher.watchedPaths, [folder.path])

        let partial = folder.appendingPathComponent("report.pdf.crdownload")
        let finished = folder.appendingPathComponent("report.pdf")
        let marker = folder.appendingPathComponent("zz-marker.txt")
        try Data("partial".utf8).write(to: partial)
        try Data("marker".utf8).write(to: marker)
        // The marker is a normal file that sorts after the partial one, so once
        // it arrives the partial file has had its chance to be reported.
        for _ in 0..<200 where !received.contains(marker) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(received.contains(partial), "a download still in progress is not an item")

        try FileManager.default.moveItem(at: partial, to: finished)
        for _ in 0..<200 where !received.contains(finished) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received.filter { $0.lastPathComponent == "report.pdf" }, [finished])
        XCTAssertFalse(received.contains(partial))
    }

    // Trigger: the island is hidden for an external display (alpha 0) but its
    // window still sits over the top centre of that display, so it swallowed
    // clicks meant for toolbars and tabs underneath.
    func testHiddenIslandsStopTakingClicks() {
        XCTAssertTrue(NotchPanel.passesClicksThrough(hiddenForApp: false, hiddenOnExternal: true))
        XCTAssertTrue(NotchPanel.passesClicksThrough(hiddenForApp: true, hiddenOnExternal: false))
        XCTAssertFalse(NotchPanel.passesClicksThrough(hiddenForApp: false, hiddenOnExternal: false))
    }

    // Trigger: opening a second copy while one runs. The second copy yields at
    // launch, but its quit still ran "clear history on quit", which emptied the
    // history file and swept the image folder the running copy uses.
    func testOnlyTheCopyThatOwnsTheHistoryClearsItOnQuit() {
        XCTAssertTrue(AppDelegate.clearsClipboardOnQuit(ownsSharedState: true, clearOnQuit: true))
        XCTAssertFalse(AppDelegate.clearsClipboardOnQuit(ownsSharedState: false, clearOnQuit: true))
        XCTAssertFalse(AppDelegate.clearsClipboardOnQuit(ownsSharedState: true, clearOnQuit: false))
    }

    // Trigger: several files dropped at once. The URLs were appended as each
    // provider finished, so Clips and the Quick Action tiles got them in
    // whatever order the loads completed.
    func testDroppedFilesKeepTheirDropOrderWhateverOrderTheyLoad() async {
        var pending: [(Int, (URL?) -> Void)] = []
        var delivered: [URL]?
        let done = expectation(description: "drop loaded")
        DropLoads.urls(count: 3, start: { index, finish in
            pending.append((index, finish))
        }, completion: { urls in
            delivered = urls
            done.fulfill()
        })
        // Finish the last-started load first, as a slow provider would.
        for (index, finish) in pending.reversed() {
            finish(URL(fileURLWithPath: "/drop/\(index).txt"))
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(delivered, (0..<3).map { URL(fileURLWithPath: "/drop/\($0).txt") })
    }
}

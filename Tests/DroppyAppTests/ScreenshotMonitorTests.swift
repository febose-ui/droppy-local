import XCTest
@testable import DroppyApp

private final class OpenRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var openedPaths: [String] = []

    func add(_ path: String) {
        lock.lock()
        openedPaths.append(path)
        lock.unlock()
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return openedPaths
    }
}

/// The screenshot folder is watched by a dispatch source whose event handler
/// used to enumerate, stat and decode a large image on the main run loop.
/// These cover the pure selection the off-main worker now performs.
final class ScreenshotMonitorTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testOnlyScreenshotNamesAreConsidered() {
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screenshot 2026-11-17 at 08.00.00.png"))
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screen Shot 2026-11-17.png"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("notes.txt"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("my-Screenshot.png"))
    }

    func testNewestPicksTheLatestRecentScreenshotAndIgnoresStaleOnes() {
        let now = Date()
        let old = URL(fileURLWithPath: "/tmp/Screenshot old.png")
        let recent = URL(fileURLWithPath: "/tmp/Screenshot recent.png")
        let newest = URL(fileURLWithPath: "/tmp/Screen Shot latest.png")
        let unrelated = URL(fileURLWithPath: "/tmp/notes.txt")
        let entries = [
            (old, now.addingTimeInterval(-3600)),
            (recent, now.addingTimeInterval(-2)),
            (newest, now.addingTimeInterval(-1)),
            (unrelated, now),
        ]
        XCTAssertEqual(ScreenshotMonitorService.newest(entries, now: now)?.0, newest)
        XCTAssertNil(ScreenshotMonitorService.newest([(old, now.addingTimeInterval(-3600))], now: now))
        XCTAssertNil(ScreenshotMonitorService.newest([], now: now))
    }

    /// Launching the app must not touch the protected screenshot folder. The
    /// first open happens only after the same explicit opt-in the tile and the
    /// Settings row use.
    @MainActor
    func testFolderIsNotOpenedUntilWatchingIsExplicitlyEnabled() {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.optIn")
        let folder = URL(fileURLWithPath: "/tmp/DroppyScreenshotMonitorOptIn", isDirectory: true)
        let recorder = OpenRecorder()
        XCTAssertFalse(ScreenshotMonitorService.shouldWatchFolder(defaults: defaults))

        let monitor = ScreenshotMonitorService(
            startMonitoring: true,
            defaults: defaults,
            folderProvider: { folder },
            openFolder: { path in
                recorder.add(path)
                return -1
            }
        )

        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(recorder.paths, [], "monitor creation alone must not open the screenshot folder")
        XCTAssertFalse(monitor.isFolderWatchingEnabled)

        monitor.setFolderWatching(true)
        let deadline = Date().addingTimeInterval(1)
        while recorder.paths.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(recorder.paths, [folder.path])
        XCTAssertTrue(ScreenshotMonitorService.shouldWatchFolder(defaults: defaults))
        XCTAssertTrue(monitor.isFolderWatchingEnabled)

        monitor.setFolderWatching(false)
        XCTAssertFalse(ScreenshotMonitorService.shouldWatchFolder(defaults: defaults))
        XCTAssertFalse(monitor.isFolderWatchingEnabled)
    }
}

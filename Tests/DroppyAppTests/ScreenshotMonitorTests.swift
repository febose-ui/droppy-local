import AppKit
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

private enum DecodeOutcome: Sendable {
    case failure
    case success
}

private final class DecodeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var outcomeQueues: [String: [DecodeOutcome]] = [:]
    private var decodedURLs: [URL] = []
    private let previewImage = NSImage(size: NSSize(width: 2, height: 2))

    func setOutcomes(_ outcomes: [DecodeOutcome], for url: URL) {
        lock.lock()
        outcomeQueues[url.path] = outcomes
        lock.unlock()
    }

    func decode(_ url: URL) -> NSImage? {
        lock.lock()
        decodedURLs.append(url)
        var queue = outcomeQueues[url.path] ?? []
        let outcome = queue.isEmpty ? DecodeOutcome.failure : queue.removeFirst()
        outcomeQueues[url.path] = queue
        lock.unlock()
        return outcome == .success ? previewImage : nil
    }

    func callCount(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return decodedURLs.filter { $0 == url }.count
    }
}

private final class RetrySchedulerRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var pendingWork: [ScreenshotMonitorService.RetryWork] = []
    private var recordedDelays: [TimeInterval] = []

    func schedule(delay: TimeInterval, work: @escaping ScreenshotMonitorService.RetryWork) {
        lock.lock()
        recordedDelays.append(delay)
        pendingWork.append(work)
        lock.unlock()
    }

    var scheduledDelays: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recordedDelays
    }

    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingWork.count
    }

    @MainActor
    @discardableResult
    func runNext() -> Bool {
        lock.lock()
        guard !pendingWork.isEmpty else {
            lock.unlock()
            return false
        }
        let work = pendingWork.removeFirst()
        lock.unlock()
        work()
        return true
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

    private func makeFixtureFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyScreenshotMonitorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.path.hasPrefix("/var/") ? "/private" + folder.path : folder.path
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func writeFixtureScreenshot(named name: String, in folder: URL, age: TimeInterval = 0) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("synthetic partial screenshot fixture".utf8).write(to: url, options: .atomic)
        if age > 0 {
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-age)],
                ofItemAtPath: url.path
            )
        }
        return url
    }

    @MainActor
    private func waitForMainActor(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 1) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    @MainActor
    private func makeWatchingMonitor(defaults: UserDefaults,
                                     folder: URL,
                                     decoder: DecodeRecorder,
                                     scheduler: RetrySchedulerRecorder) async -> ScreenshotMonitorService {
        let quietPath = folder.appendingPathComponent(".watch-token").path
        FileManager.default.createFile(atPath: quietPath, contents: Data())
        let monitor = ScreenshotMonitorService(
            startMonitoring: false,
            defaults: defaults,
            folderProvider: { folder },
            openFolder: { _ in open(quietPath, O_EVTONLY) },
            imageDecoder: { decoder.decode($0) },
            retryScheduler: { scheduler.schedule(delay: $0, work: $1) }
        )
        monitor.setFolderWatching(true)
        let watching = await waitForMainActor { monitor.isWatchingFolder }
        XCTAssertTrue(watching, "the synthetic folder should start watching")
        return monitor
    }

    func testOnlyScreenshotNamesAreConsidered() {
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screenshot 2026-11-17 at 08.00.00.png"))
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screen Shot 2026-11-17.png"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("notes.txt"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("my-Screenshot.png"))
    }

    func testPreviewDecoderRejectsIncompleteSyntheticImageData() throws {
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        let complete = folder.appendingPathComponent("complete.png")
        let truncated = folder.appendingPathComponent("truncated.png")
        try png.write(to: complete)
        try png.dropLast(7).write(to: truncated)

        XCTAssertNotNil(ScreenshotMonitorService.decodePreviewImage(complete))
        XCTAssertNil(ScreenshotMonitorService.decodePreviewImage(truncated))
    }

    /// The HUD preview is 96 px wide. Retaining the original screenshot in
    /// `latestScreenshot` costs millions of pixels for days until another
    /// screenshot arrives; the folder decoder must therefore hand the card a
    /// bounded thumbnail and leave full-resolution reads to explicit actions.
    func testPreviewDecoderReturnsABoundedThumbnailNotTheOriginalBitmap() throws {
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(bitmap.bitmapData!, 180, bitmap.bytesPerRow * bitmap.pixelsHigh)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let url = folder.appendingPathComponent("large.png")
        try data.write(to: url)

        let image = try XCTUnwrap(ScreenshotMonitorService.decodePreviewImage(url))
        let originalBytes = 2400 * 1600 * 4
        let thumbnailBytes = Int(image.size.width * image.size.height * 4)
        print("SCREENSHOT_PREVIEW_PIXELS original_bytes=\(originalBytes) preview=\(image.size.width)x\(image.size.height) preview_bytes=\(thumbnailBytes)")
        XCTAssertLessThanOrEqual(image.size.width, 96)
        XCTAssertLessThanOrEqual(image.size.height, 96)
        XCTAssertLessThan(thumbnailBytes, originalBytes / 100)
    }

    /// Copy and Annotate must still operate on the original capture even
    /// though the visible card now keeps only its thumbnail.
    @MainActor
    func testExplicitActionsResolveTheOriginalFromAPreviewBackedItem() async throws {
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(bitmap.bitmapData!, 90, bitmap.bytesPerRow * bitmap.pixelsHigh)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("large.png"))
        let url = folder.appendingPathComponent("large.png")
        let preview = try XCTUnwrap(ScreenshotMonitorService.decodePreviewImage(url))
        let item = ScreenshotItem(filename: url.lastPathComponent, url: url, image: preview, imageIsPreview: true)

        let monitor = ScreenshotMonitorService(startMonitoring: false, defaults: TestDefaults.make("Screenshot.fullResolution").defaults)
        guard let full = await monitor.fullResolutionImage(for: item) else {
            return XCTFail("explicit action must resolve the original screenshot")
        }
        print("SCREENSHOT_ACTION_PIXELS preview=\(preview.size.width)x\(preview.size.height) action=\(full.size.width)x\(full.size.height)")
        XCTAssertEqual(full.size.width, 1200)
        XCTAssertEqual(full.size.height, 800)
        XCTAssertEqual(ScreenshotMonitorService.fullCGImageForOCR(url)?.width, 1200)
        XCTAssertEqual(ScreenshotMonitorService.fullCGImageForOCR(url)?.height, 800)
    }

    func testPreviewDecoderAcceptsCompleteSyntheticScreenshotFormats() throws {
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(bitmap.bitmapData!, 255, bitmap.bytesPerRow * bitmap.pixelsHigh)
        for (type, ext) in [(NSBitmapImageRep.FileType.png, "png"), (.jpeg, "jpg"), (.gif, "gif")] as [(NSBitmapImageRep.FileType, String)] {
            let data = try XCTUnwrap(bitmap.representation(using: type, properties: [:]))
            let url = folder.appendingPathComponent("complete.\(ext)")
            try data.write(to: url)
            XCTAssertNotNil(ScreenshotMonitorService.decodePreviewImage(url), ext)
        }

        let pdf = folder.appendingPathComponent("complete.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 8, height: 8)
        let consumer = try XCTUnwrap(CGDataConsumer(url: pdf as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(mediaBox)
        context.endPDFPage()
        context.closePDF()
        XCTAssertNotNil(ScreenshotMonitorService.decodePreviewImage(pdf), "pdf")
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

    @MainActor
    func testNilThenSuccessfulDecodeRetriesAndAnnouncesOnce() async throws {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.retryOnce")
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try writeFixtureScreenshot(named: "Screenshot partial-write.png", in: folder)
        let decoder = DecodeRecorder()
        decoder.setOutcomes([.failure, .success, .success], for: file)
        let scheduler = RetrySchedulerRecorder()
        let monitor = await makeWatchingMonitor(defaults: defaults, folder: folder, decoder: decoder, scheduler: scheduler)
        defer { monitor.setFolderWatching(false) }

        monitor.checkForNewScreenshots()
        let decodedOnce = await waitForMainActor { decoder.callCount(for: file) == 1 }
        XCTAssertTrue(decodedOnce, "the initial scan decodes once")
        XCTAssertNil(monitor.latestScreenshot, "a nil decode must not announce or be marked shown")
        let retryScheduled = await waitForMainActor { scheduler.pendingCount == 1 }
        XCTAssertTrue(retryScheduled, "the failed decode should schedule a bounded retry")
        XCTAssertEqual(scheduler.scheduledDelays, [ScreenshotMonitorService.decodeRetryDelays[0]])

        XCTAssertTrue(scheduler.runNext(), "the recorded retry should be present")
        let decodedTwice = await waitForMainActor { decoder.callCount(for: file) == 2 }
        XCTAssertTrue(decodedTwice, "the retry decodes the same file")
        let announced = await waitForMainActor { monitor.latestScreenshot?.url == file }
        XCTAssertTrue(announced, "the successful retry announces the screenshot")
        XCTAssertEqual(monitor.latestScreenshot?.filename, file.lastPathComponent)
        XCTAssertEqual(decoder.callCount(for: file), 2)
        XCTAssertEqual(scheduler.scheduledDelays.count, 1, "a successful decode must not schedule further retries")

        let announcedID = monitor.latestScreenshot?.id
        monitor.checkForNewScreenshots()
        let decodedAgain = await waitForMainActor { decoder.callCount(for: file) == 3 }
        XCTAssertTrue(decodedAgain, "a repeated folder event still reaches the duplicate guard")
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(monitor.latestScreenshot?.id, announcedID, "the same screenshot must not announce twice")
    }

    @MainActor
    func testDecodeRetriesAreBoundedWhenTheyAllFail() async throws {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.retriesExhausted")
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try writeFixtureScreenshot(named: "Screenshot incomplete.png", in: folder)
        let decoder = DecodeRecorder()
        let outcomes = [DecodeOutcome](repeating: .failure, count: ScreenshotMonitorService.decodeRetryDelays.count + 1) + [.success]
        decoder.setOutcomes(outcomes, for: file)
        let scheduler = RetrySchedulerRecorder()
        let monitor = await makeWatchingMonitor(defaults: defaults, folder: folder, decoder: decoder, scheduler: scheduler)
        defer { monitor.setFolderWatching(false) }

        monitor.checkForNewScreenshots()
        for attempt in 0...ScreenshotMonitorService.decodeRetryDelays.count {
            let decoded = await waitForMainActor { decoder.callCount(for: file) == attempt + 1 }
            XCTAssertTrue(decoded, "decode attempt \(attempt + 1) should run")
            XCTAssertNil(monitor.latestScreenshot)
            guard attempt < ScreenshotMonitorService.decodeRetryDelays.count else { continue }
            let retryScheduled = await waitForMainActor { scheduler.pendingCount == 1 }
            XCTAssertTrue(retryScheduled, "failure \(attempt + 1) should schedule one retry")
            XCTAssertTrue(scheduler.runNext())
        }

        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(decoder.callCount(for: file), ScreenshotMonitorService.decodeRetryDelays.count + 1)
        XCTAssertEqual(scheduler.scheduledDelays, ScreenshotMonitorService.decodeRetryDelays)
        XCTAssertEqual(scheduler.pendingCount, 0, "the final failure must not schedule another retry")
        XCTAssertNil(monitor.latestScreenshot, "an undecodable screenshot never announces")

        monitor.checkForNewScreenshots()
        let laterEventDecoded = await waitForMainActor { decoder.callCount(for: file) == ScreenshotMonitorService.decodeRetryDelays.count + 2 }
        XCTAssertTrue(laterEventDecoded, "because the path was never marked shown, a later event may scan it again")
        let announced = await waitForMainActor { monitor.latestScreenshot?.url == file }
        XCTAssertTrue(announced, "a successful later decode still announces exactly once")
    }

    @MainActor
    func testNewerFilePrecedenceCancelsRetryBeforeDecodeWithoutANewScan() async throws {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.newerFilePrecedence")
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let older = try writeFixtureScreenshot(named: "Screenshot precedence older.png", in: folder, age: 1)
        let decoder = DecodeRecorder()
        decoder.setOutcomes([.failure, .success], for: older)
        let scheduler = RetrySchedulerRecorder()
        let monitor = await makeWatchingMonitor(defaults: defaults, folder: folder, decoder: decoder, scheduler: scheduler)
        defer { monitor.setFolderWatching(false) }

        monitor.checkForNewScreenshots()
        let olderDecoded = await waitForMainActor { decoder.callCount(for: older) == 1 }
        XCTAssertTrue(olderDecoded)
        let retryScheduled = await waitForMainActor { scheduler.pendingCount == 1 }
        XCTAssertTrue(retryScheduled)

        let newer = try writeFixtureScreenshot(named: "Screenshot precedence newer.png", in: folder)
        decoder.setOutcomes([.success], for: newer)
        XCTAssertTrue(scheduler.runNext())
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(decoder.callCount(for: older), 1, "a newer file must cancel the older retry before decoding")
        XCTAssertEqual(decoder.callCount(for: newer), 0, "the cancelled retry must not decode the newer file as its target")
        XCTAssertNil(monitor.latestScreenshot)

        monitor.checkForNewScreenshots()
        let newerDecoded = await waitForMainActor { decoder.callCount(for: newer) == 1 }
        XCTAssertTrue(newerDecoded)
        let newerAnnounced = await waitForMainActor { monitor.latestScreenshot?.url == newer }
        XCTAssertTrue(newerAnnounced, "a later scan still announces the newer screenshot exactly once")
        XCTAssertEqual(decoder.callCount(for: older), 1)
        XCTAssertEqual(decoder.callCount(for: newer), 1)
    }

    @MainActor
    func testStoppingWatchingCancelsPendingDecodeRetry() async throws {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.stopCancelsRetry")
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try writeFixtureScreenshot(named: "Screenshot stopped.png", in: folder)
        let decoder = DecodeRecorder()
        decoder.setOutcomes([.failure, .success], for: file)
        let scheduler = RetrySchedulerRecorder()
        let monitor = await makeWatchingMonitor(defaults: defaults, folder: folder, decoder: decoder, scheduler: scheduler)
        defer { monitor.setFolderWatching(false) }

        monitor.checkForNewScreenshots()
        let decodedOnce = await waitForMainActor { decoder.callCount(for: file) == 1 }
        XCTAssertTrue(decodedOnce)
        let retryScheduled = await waitForMainActor { scheduler.pendingCount == 1 }
        XCTAssertTrue(retryScheduled)

        monitor.setFolderWatching(false)
        XCTAssertTrue(scheduler.runNext(), "the already-recorded closure can fire, but must be generation-cancelled")
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(decoder.callCount(for: file), 1, "stopping the watcher must prevent the retry decode")
        XCTAssertNil(monitor.latestScreenshot)
    }

    @MainActor
    func testNewerScreenshotSupersedesPendingRetryWithoutDuplicateAnnouncement() async throws {
        let (_, defaults) = TestDefaults.make("ScreenshotMonitorTests.newerPrecedence")
        let folder = try makeFixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let older = try writeFixtureScreenshot(named: "Screenshot older.png", in: folder, age: 1)
        let decoder = DecodeRecorder()
        decoder.setOutcomes([.failure, .success], for: older)
        let scheduler = RetrySchedulerRecorder()
        let monitor = await makeWatchingMonitor(defaults: defaults, folder: folder, decoder: decoder, scheduler: scheduler)
        defer { monitor.setFolderWatching(false) }

        monitor.checkForNewScreenshots()
        let olderDecoded = await waitForMainActor { decoder.callCount(for: older) == 1 }
        XCTAssertTrue(olderDecoded)
        let retryScheduled = await waitForMainActor { scheduler.pendingCount == 1 }
        XCTAssertTrue(retryScheduled)

        let newer = try writeFixtureScreenshot(named: "Screenshot newer.png", in: folder)
        decoder.setOutcomes([.success], for: newer)
        monitor.checkForNewScreenshots()
        let newerAnnounced = await waitForMainActor { monitor.latestScreenshot?.url == newer }
        XCTAssertTrue(newerAnnounced, "the newer screenshot should win before the old retry fires")
        let announcedID = monitor.latestScreenshot?.id

        XCTAssertTrue(scheduler.runNext())
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(decoder.callCount(for: older), 1, "the superseded retry must not decode the older file")
        XCTAssertEqual(decoder.callCount(for: newer), 1)
        XCTAssertEqual(monitor.latestScreenshot?.id, announcedID, "the newer screenshot must not be announced twice")
    }

    /// Launching the app must not touch the protected screenshot folder. The
    /// first open happens only after the same explicit opt-in the tile and the
    /// Settings row use.
    @MainActor
    func testFolderIsNotOpenedUntilWatchingIsExplicitlyEnabled() async {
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
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(recorder.paths, [folder.path])
        XCTAssertTrue(ScreenshotMonitorService.shouldWatchFolder(defaults: defaults))
        XCTAssertTrue(monitor.isFolderWatchingEnabled)

        monitor.setFolderWatching(false)
        XCTAssertFalse(ScreenshotMonitorService.shouldWatchFolder(defaults: defaults))
        XCTAssertFalse(monitor.isFolderWatchingEnabled)
    }
}

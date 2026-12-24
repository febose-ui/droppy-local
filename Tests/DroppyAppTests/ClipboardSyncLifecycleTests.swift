import SwiftUI
import XCTest
@testable import DroppyApp

/// Counts writes to the merge watermark, the preference a merge rewrites.
private final class CountingDefaults: UserDefaults {
    var watermarkWrites = 0
    override init?(suiteName suitename: String?) { super.init(suiteName: suitename) }
    override func set(_ value: Any?, forKey defaultName: String) {
        if defaultName == "clipboard.sync.merged" { watermarkWrites += 1 }
        super.set(value, forKey: defaultName)
    }
}

/// Reports the same peer watermark on every read, as an idle iCloud folder would.
private actor UnchangingSyncStorage: ClipboardSyncStorage {
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) -> Bool { true }
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]]) {
        ([], ["PEER.json": 1_000], seenUpTo)
    }
}

private actor SuspendedSyncStorage: ClipboardSyncStorage {
    private var continuation: CheckedContinuation<([ClipboardSync.SharedClip], [String: Double], [String: [String]]), Never>?
    private(set) var reads = 0
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) -> Bool { true }
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) async -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]]) {
        reads += 1
        return await withCheckedContinuation { continuation = $0 }
    }
    func finish() {
        continuation?.resume(returning: ([.init(text: "stale remote", date: Date())], ["OTHER.json": 123], [:]))
        continuation = nil
    }
}

/// A storage whose writes fail until told otherwise.
private actor FlakySyncStorage: ClipboardSyncStorage {
    private var working = false
    func startWorking() { working = true }
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) -> Bool { working }
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]]) {
        ([], mergedUpTo, seenUpTo)
    }
}

@MainActor
final class ClipboardSyncLifecycleTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testDisableRejectsAnAlreadyStartedMergeAndItsWatermark() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let storage = SuspendedSyncStorage()
        let sync = ClipboardSync(folder: .init(fileURLWithPath: "/unused"), defaults: defaults, storage: storage)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let task = try XCTUnwrap(sync.mergeOthers(into: clipboard))
        for _ in 0..<100 {
            if await storage.reads > 0 { break }
            await Task.yield()
        }
        let reads = await storage.reads
        XCTAssertEqual(reads, 1)
        // Repeated refreshes coalesce rather than racing over the watermark.
        sync.mergeOthers(into: clipboard)
        defaults.set(false, forKey: ClipboardSync.enabledKey)
        sync.apply(to: clipboard)
        await storage.finish()
        await task.value
        XCTAssertTrue(clipboard.items.isEmpty)
        XCTAssertNil(defaults.object(forKey: "clipboard.sync.merged"))
        let finalReads = await storage.reads
        XCTAssertEqual(finalReads, 1)
    }

    func testNewestQueuedSnapshotWinsAndDisabledWritesDoNotRun() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sync = ClipboardSync(folder: folder, defaults: defaults)
        let old = sync.writeOwn([.init(type: .all, text: "old")])
        let newest = sync.writeOwn([.init(type: .all, text: "new")])
        await old?.value
        await newest?.value
        let file = folder.appendingPathComponent(sync.machineID + ".json")
        let clips = try JSONDecoder().decode([ClipboardSync.SharedClip].self, from: Data(contentsOf: file))
        XCTAssertEqual(clips.map(\.text), ["new"])

        let cancelled = sync.writeOwn([.init(type: .all, text: "disabled")])
        defaults.set(false, forKey: ClipboardSync.enabledKey)
        sync.apply(to: ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard()))
        await cancelled?.value
        XCTAssertNil(sync.writeOwn([.init(type: .all, text: "must not write")]))
        let kept = try JSONDecoder().decode([ClipboardSync.SharedClip].self, from: Data(contentsOf: file))
        XCTAssertEqual(kept.map(\.text), ["new"])
    }

    /// Merges run every minute. The first one records a new peer watermark;
    /// the repeats find nothing new and must not rewrite the preference.
    func testRepeatMergeWithUnchangedWatermarkDoesNotRewritePreferences() async throws {
        let name = TestDefaults.make().name
        let defaults = try XCTUnwrap(CountingDefaults(suiteName: name))
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let sync = ClipboardSync(folder: .init(fileURLWithPath: "/unused"), defaults: defaults, storage: UnchangingSyncStorage())
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())

        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(defaults.watermarkWrites, 1)
        XCTAssertEqual(defaults.dictionary(forKey: "clipboard.sync.merged") as? [String: Double], ["PEER.json": 1_000])

        await sync.mergeOthers(into: clipboard)?.value
        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(defaults.watermarkWrites, 1)
        XCTAssertTrue(clipboard.items.isEmpty)
    }

    /// A peer can add a clip whose date is older than everything seen before
    /// (clock step, or a rewrite after trimming). It is still a new clip and
    /// must not be hidden forever by the timestamp watermark.
    func testClipOlderThanWatermarkIsImportedOnce() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sync = ClipboardSync(folder: folder, defaults: defaults)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let peer = folder.appendingPathComponent("PEER.json")
        let first = ClipboardSync.SharedClip(text: "first", date: Date(timeIntervalSince1970: 200))
        let second = ClipboardSync.SharedClip(text: "second", date: Date(timeIntervalSince1970: 170))
        try JSONEncoder().encode([first]).write(to: peer)

        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(clipboard.items.map(\.text), ["first"])
        XCTAssertEqual((defaults.dictionary(forKey: "clipboard.sync.merged") as? [String: Double])?["PEER.json"], 200)

        try JSONEncoder().encode([first, second]).write(to: peer)
        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(clipboard.items.map(\.text), ["first", "second"])

        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(clipboard.items.map(\.text), ["first", "second"], "the older clip is imported only once")
    }

    /// A full peer file (200 clips) that trims its oldest entry and gains a
    /// clock-stepped clip must offer that clip exactly once, not every merge.
    func testClockSteppedClipInAFullPeerFileIsOfferedOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let peer = folder.appendingPathComponent("PEER.json")
        let full = (0..<ClipboardSync.maximumShared).map {
            ClipboardSync.SharedClip(text: "clip \($0)", date: Date(timeIntervalSince1970: 10_000 + Double($0)))
        }
        try JSONEncoder().encode(full).write(to: peer)
        let (first, merged, seen) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: [:], seenUpTo: [:])
        XCTAssertEqual(first.count, ClipboardSync.maximumShared)

        let stepped = ClipboardSync.SharedClip(text: "stepped", date: Date(timeIntervalSince1970: 5_000))
        try JSONEncoder().encode([stepped] + full.dropFirst()).write(to: peer)
        let (second, merged2, seen2) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: merged, seenUpTo: seen)
        XCTAssertEqual(second.map(\.text), ["stepped"])
        let (third, _, seen3) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: merged2, seenUpTo: seen2)
        XCTAssertTrue(third.isEmpty, "the clock-stepped clip must not be re-offered")
        XCTAssertLessThanOrEqual(seen3["PEER.json"]?.count ?? 0, ClipboardSync.maximumShared)
    }

    func testInvalidMachineIDCannotEscapeSyncFolder() {
        let defaults = TestDefaults.make().defaults
        defaults.set("../../other-file", forKey: "clipboard.sync.machineID")
        let sync = ClipboardSync(defaults: defaults)
        XCTAssertNotNil(UUID(uuidString: sync.machineID))
        XCTAssertFalse(sync.machineID.contains("/"))
        XCTAssertEqual(sync.machineID, sync.machineID)
    }

    /// A failed sync write must not be silent: the problem stays published
    /// until a later write succeeds, so Settings can show it.
    func testAFailedSyncWriteIsVisibleUntilItSucceeds() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let storage = FlakySyncStorage()
        let sync = ClipboardSync(folder: .init(fileURLWithPath: "/unused"), defaults: defaults, storage: storage)
        XCTAssertNil(sync.writeProblem)
        await sync.writeOwn([.init(type: .all, text: "hello")])?.value
        XCTAssertNotNil(sync.writeProblem, "a failed write must not be silent")
        await storage.startWorking()
        await sync.writeOwn([.init(type: .all, text: "hello again")])?.value
        XCTAssertNil(sync.writeProblem, "a later success clears the problem")
    }

    /// The real file storage reports failure too: a parent path that is a
    /// file, not a directory, cannot hold the sync folder.
    func testRealStorageWriteFailureIsVisible() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("sync-blocker-\(UUID())")
        try Data("not a folder".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let sync = ClipboardSync(folder: blocker.appendingPathComponent("Clipboard", isDirectory: true), defaults: defaults)
        await sync.writeOwn([.init(type: .all, text: "hello")])?.value
        XCTAssertNotNil(sync.writeProblem, "an unwritable sync folder must surface, not vanish in try?")
    }

    /// The notice renders offscreen with a real problem sentence, the way
    /// MediaRecoveryRow's render test covers the media denial row.
    func testSyncProblemNoticeRenders() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        let storage = FlakySyncStorage()
        let sync = ClipboardSync(folder: .init(fileURLWithPath: "/unused"), defaults: defaults, storage: storage)
        await sync.writeOwn([.init(type: .all, text: "hello")])?.value
        let problem = try XCTUnwrap(sync.writeProblem)
        let renderer = ImageRenderer(content: SyncProblemNotice(problem: problem).padding().frame(width: 400))
        let image = try XCTUnwrap(renderer.nsImage)
        XCTAssertEqual(image.size.width, 400)
        XCTAssertGreaterThan(image.size.height, 30)
    }

    func testReadOthersSkipsSymlinksOversizedFilesAndSurvivesExtremeDates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-safe-\(UUID())")
        let folder = root.appendingPathComponent("Clipboard", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let outside = root.appendingPathComponent("outside.json")
        let secret = [ClipboardSync.SharedClip(text: "outside", date: Date(timeIntervalSince1970: 100))]
        try JSONEncoder().encode(secret).write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("LINK.json"), withDestinationURL: outside)

        let huge = folder.appendingPathComponent("HUGE.json")
        try Data(repeating: UInt8(ascii: " "), count: ClipboardSync.maxPeerFileBytes + 1).write(to: huge)

        let extreme = folder.appendingPathComponent("EXTREME.json")
        let extremeClip = [ClipboardSync.SharedClip(text: "far", date: Date(timeIntervalSince1970: 1e18))]
        try JSONEncoder().encode(extremeClip).write(to: extreme)

        let (incoming, _, seen) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: [:], seenUpTo: [:])
        XCTAssertEqual(incoming.map(\.text), ["far"])
        XCTAssertNil(seen["LINK.json"])
        XCTAssertNil(seen["HUGE.json"])
        XCTAssertEqual(seen["EXTREME.json"]?.count, 1)
    }
}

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
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) {}
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]]) {
        ([], ["PEER.json": 1_000], seenUpTo)
    }
}

private actor SuspendedSyncStorage: ClipboardSyncStorage {
    private var continuation: CheckedContinuation<([ClipboardSync.SharedClip], [String: Double], [String: [String]]), Never>?
    private(set) var reads = 0
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) {}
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
}

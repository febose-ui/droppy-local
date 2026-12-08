import AppKit
import os
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Verifies passive off-main-actor availability checking in Clips:
/// - Render, scroll, and re-render never block the main thread on slow disk
///   identity reads (tested with a deterministic slow-filesystem double; no
///   remote share is mounted or touched).
/// - Visible clips are not redundantly rescanned and caching stays bounded.
/// - Pending state stays neutral (never falsely Missing).
/// - Late/out-of-order completions after scroll, reuse, removal, or fresh
///   capture at the same path cannot corrupt another clip or newer state.
/// - Cached `.available` never authorizes Copy, drag, Quick Look, Share, or
///   Save to Notes; every point-of-use check still verifies live on disk.
@MainActor
final class ClipAvailabilityTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Deterministic filesystem test doubles

    private final class SlowProbeDouble: @unchecked Sendable {
        private let lock = NSLock()
        let delay: TimeInterval
        private(set) var totalCalls = 0
        private(set) var mainThreadCalls = 0
        private(set) var callsByPath: [String: Int] = [:]

        init(delay: TimeInterval) {
            self.delay = delay
        }

        func reset() {
            lock.lock()
            totalCalls = 0
            mainThreadCalls = 0
            callsByPath = [:]
            lock.unlock()
        }

        func snapshot() -> (total: Int, mainThread: Int, maxPerPath: Int, uniquePaths: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (totalCalls, mainThreadCalls, callsByPath.values.max() ?? 0, callsByPath.count)
        }

        var probe: ClipFileProbe {
            ClipFileProbe(
                matchesIdentity: { [self] recorded, url in
                    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                    record(path: url.path)
                    return FileIdentity.matches(recorded, url)
                },
                fileExists: { [self] path in
                    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                    record(path: path)
                    return FileManager.default.fileExists(atPath: path)
                }
            )
        }

        private func record(path: String) {
            let onMain = Thread.isMainThread
            lock.lock()
            totalCalls += 1
            if onMain { mainThreadCalls += 1 }
            callsByPath[path, default: 0] += 1
            lock.unlock()
        }
    }

    /// Gated double for deterministic pending and out-of-order completion tests.
    private final class GatedProbeDouble: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [String: @Sendable (String, URL) -> Bool?] = [:]
        private(set) var mainThreadCalls = 0
        private(set) var totalCalls = 0

        func setHandler(forPath path: String, _ handler: @escaping @Sendable (String, URL) -> Bool?) {
            lock.lock()
            handlers[path] = handler
            lock.unlock()
        }

        func counts() -> (total: Int, mainThread: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (totalCalls, mainThreadCalls)
        }

        var probe: ClipFileProbe {
            ClipFileProbe(
                matchesIdentity: { [self] recorded, url in
                    let onMain = Thread.isMainThread
                    lock.lock()
                    totalCalls += 1
                    if onMain { mainThreadCalls += 1 }
                    let handler = handlers[url.path]
                    lock.unlock()
                    if let handler { return handler(recorded, url) }
                    return FileIdentity.matches(recorded, url)
                },
                fileExists: { [self] path in
                    let onMain = Thread.isMainThread
                    lock.lock()
                    totalCalls += 1
                    if onMain { mainThreadCalls += 1 }
                    lock.unlock()
                    return FileManager.default.fileExists(atPath: path)
                }
            )
        }
    }

    // MARK: - 1. Render / scroll responsiveness & no duplicate scans

    /// Mixed batch of text, single-file, and 3-file group clips under a
    /// deterministic 50ms slow-filesystem double. Before the fix, initial
    /// render alone executed 183 main-thread identity reads (up to 9x per path)
    /// and blocked for >4s at 15ms/stat (>9s at 50ms/stat). After the fix,
    /// card and list layouts do 0 main-thread reads, stay responsive, and
    /// deduplicate/cache background scans per clip.
    func testRenderAndScrollDoNotBlockMainThreadOnSlowFilesystem() async throws {
        // Warm AppKit/SwiftUI hosting once on an empty view so cold-start
        // framework setup does not skew timing.
        let warmService = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let (warmWindow, warmHosting) = hostClips(warmService, layout: "New clipboard")
        warmHosting.layoutSubtreeIfNeeded()
        warmWindow.displayIfNeeded()
        warmWindow.close()

        let slow = SlowProbeDouble(delay: 0.05)
        let (service, items) = try makeBatch(fileCount: 6, groupCount: 6, groupSize: 3, textCount: 6, probe: slow.probe)
        let store = ClipAvailabilityStore(probe: slow.probe, currentItems: { [weak service] in service?.items ?? [] })
        slow.reset()

        // Card grid layout ("New clipboard")
        let t0 = CFAbsoluteTimeGetCurrent()
        let (window, hosting) = hostClips(service, availability: store, layout: "New clipboard")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let renderMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let afterRender = slow.snapshot()

        // Scroll through the grid and force layout + display.
        let t1 = CFAbsoluteTimeGetCurrent()
        scrollThrough(hosting: hosting, window: window)
        let scrollMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        let afterScroll = slow.snapshot()

        // Re-render via search narrow + clear.
        let t2 = CFAbsoluteTimeGetCurrent()
        service.searchQuery = "single"
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let rerenderMs = (CFAbsoluteTimeGetCurrent() - t2) * 1000
        let afterRerender = slow.snapshot()

        // Classic row layout (LazyVStack of clipRow)
        let listStore = ClipAvailabilityStore(probe: slow.probe, currentItems: { [weak service] in service?.items ?? [] })
        let t3 = CFAbsoluteTimeGetCurrent()
        let (listWindow, listHosting) = hostClips(service, availability: listStore, layout: "Classic")
        listHosting.layoutSubtreeIfNeeded()
        listWindow.displayIfNeeded()
        scrollThrough(hosting: listHosting, window: listWindow)
        let listMs = (CFAbsoluteTimeGetCurrent() - t3) * 1000
        let afterList = slow.snapshot()

        print(String(
            format: "CLIP_AVAIL_AFTER cardRender=%.1fms (main=%d) cardScroll=%.1fms (main=%d) cardRerender=%.1fms (main=%d) listRenderScroll=%.1fms (main=%d)",
            renderMs, afterRender.mainThread, scrollMs, afterScroll.mainThread,
            rerenderMs, afterRerender.mainThread, listMs, afterList.mainThread
        ))

        XCTAssertEqual(afterRender.mainThread, 0, "initial card render must not run file identity reads on main thread")
        XCTAssertEqual(afterScroll.mainThread, 0, "card scrolling must not run file identity reads on main thread")
        XCTAssertEqual(afterRerender.mainThread, 0, "card re-render must not run file identity reads on main thread")
        XCTAssertEqual(afterList.mainThread, 0, "list layout render/scroll must not run file identity reads on main thread")

        // Synchronous path at 50ms/read blocked >9000ms for render alone;
        // off-main-actor render and scroll stay a small fraction of a single batch.
        XCTAssertLessThan(renderMs, 400, "card render should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(scrollMs, 400, "card scroll should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(rerenderMs, 400, "card re-render should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(listMs, 400, "list render+scroll should not block on slow 50ms filesystem reads")

        // Let every file clip complete off-main-actor via the store, then verify
        // zero duplicate scans on subsequent schedule attempts.
        window.close()
        listWindow.close()
        store.cancelAll()
        listStore.cancelAll()

        let fastSlow = SlowProbeDouble(delay: 0.005)
        let dedupStore = ClipAvailabilityStore(probe: fastSlow.probe, currentItems: { [weak service] in service?.items ?? [] })
        for item in items { _ = dedupStore.scheduleCheckIfNeeded(for: item) }
        // Scheduling a second pass while in-flight must not duplicate work.
        for item in items { XCTAssertFalse(dedupStore.scheduleCheckIfNeeded(for: item)) }
        try await waitUntil { dedupStore.inFlightCount == 0 }
        let afterFirstPass = fastSlow.snapshot()
        XCTAssertEqual(afterFirstPass.mainThread, 0, "all passive checks run off the main thread")
        XCTAssertEqual(afterFirstPass.maxPerPath, 1, "each file path is scanned once, not duplicated")
        XCTAssertEqual(afterFirstPass.uniquePaths, 24, "6 single files + 6*3 group members = 24 paths; text clips untouched")

        // Scheduling again while cached within TTL must perform zero additional reads.
        for item in items { XCTAssertFalse(dedupStore.scheduleCheckIfNeeded(for: item)) }
        XCTAssertEqual(fastSlow.snapshot().total, afterFirstPass.total, "cached clips are not rescanned within TTL")
        for item in items {
            XCTAssertEqual(dedupStore.status(for: item), .available)
        }
    }

    // MARK: - 2. Neutral pending state (never falsely Missing)

    func testPendingStateIsNeutralUntilBackgroundCheckCompletes() async throws {
        let dir = try makeFolder()
        let okFile = dir.appendingPathComponent("ok.txt")
        let replacedFile = dir.appendingPathComponent("replaced.txt")
        try Data("ok".utf8).write(to: okFile)
        try Data("orig".utf8).write(to: replacedFile)

        let okIDs = try XCTUnwrap(ClipboardItem.identities(of: [okFile.path]))
        let repIDs = try XCTUnwrap(ClipboardItem.identities(of: [replacedFile.path]))
        try replace(replacedFile, in: dir)

        let okItem = ClipboardItem(type: .files, text: okFile.path, detail: "Copied file", fileIDs: okIDs)
        let repItem = ClipboardItem(type: .files, text: replacedFile.path, detail: "Copied file", fileIDs: repIDs)

        let gated = GatedProbeDouble()
        let enteredOK = DispatchSemaphore(value: 0)
        let releaseOK = DispatchSemaphore(value: 0)
        let enteredRep = DispatchSemaphore(value: 0)
        let releaseRep = DispatchSemaphore(value: 0)

        gated.setHandler(forPath: okFile.path) { recorded, url in
            enteredOK.signal()
            releaseOK.wait()
            return FileIdentity.matches(recorded, url)
        }
        gated.setHandler(forPath: replacedFile.path) { recorded, url in
            enteredRep.signal()
            releaseRep.wait()
            return FileIdentity.matches(recorded, url)
        }

        let store = ClipAvailabilityStore(probe: gated.probe, currentItems: { [okItem, repItem] })
        // Before check finishes, both report neutral `.pending`, never `.missing`.
        XCTAssertEqual(store.status(for: okItem), .pending)
        XCTAssertEqual(store.status(for: repItem), .pending)

        XCTAssertTrue(store.scheduleCheckIfNeeded(for: okItem))
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: repItem))

        // Wait until both background workers are actually inside the probe.
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                enteredOK.wait()
                enteredRep.wait()
                c.resume()
            }
        }
        XCTAssertEqual(store.status(for: okItem), .pending, "still neutral while check is in flight")
        XCTAssertEqual(store.status(for: repItem), .pending, "never falsely marked Missing before check finishes")

        releaseOK.signal()
        releaseRep.signal()
        try await waitUntil { store.inFlightCount == 0 }

        XCTAssertEqual(store.status(for: okItem), .available)
        XCTAssertEqual(store.status(for: repItem), .missing)
        XCTAssertEqual(gated.counts().mainThread, 0)
    }

    // MARK: - 3. Bounded caching & TTL expiry

    func testBoundedCacheEvictsLeastRecentlyUsedAndRespectsTTL() async throws {
        let dir = try makeFolder()
        var items: [ClipboardItem] = []
        for i in 0..<5 {
            let file = dir.appendingPathComponent("f\(i).txt")
            try Data("f\(i)".utf8).write(to: file)
            let ids = try XCTUnwrap(ClipboardItem.identities(of: [file.path]))
            items.append(ClipboardItem(type: .files, text: file.path, detail: "Copied file", fileIDs: ids))
        }

        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let probe = SlowProbeDouble(delay: 0)
        let store = ClipAvailabilityStore(
            probe: probe.probe,
            maxEntries: 3,
            ttl: 10,
            now: { clock },
            currentItems: { items }
        )

        for item in items {
            XCTAssertTrue(store.scheduleCheckIfNeeded(for: item))
            try await waitUntil { store.inFlightCount == 0 }
            XCTAssertLessThanOrEqual(store.cachedCount, 3, "cache must stay bounded to maxEntries")
        }
        XCTAssertEqual(store.cachedCount, 3)
        XCTAssertEqual(store.status(for: items[0]), .pending, "oldest entry evicted")
        XCTAssertEqual(store.status(for: items[1]), .pending, "second oldest entry evicted")
        XCTAssertEqual(store.status(for: items[4]), .available, "most recent entries retained")

        // Within TTL, re-checking cached item[4] does not re-scan.
        let before = probe.snapshot().total
        XCTAssertFalse(store.scheduleCheckIfNeeded(for: items[4]))
        XCTAssertEqual(probe.snapshot().total, before)

        // Advancing clock past TTL allows a single refresh off the main thread.
        clock = clock.addingTimeInterval(11)
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: items[4]))
        try await waitUntil { store.inFlightCount == 0 }
        XCTAssertEqual(probe.snapshot().total, before + 1)
        XCTAssertEqual(probe.snapshot().mainThread, 0)
    }

    // MARK: - 4. Late / out-of-order completion & scroll/reuse/history changes

    func testLateOutOfOrderCompletionCannotOverwriteNewerStateOrWrongClip() async throws {
        let dir = try makeFolder()
        let fileA = dir.appendingPathComponent("a.txt")
        let fileB = dir.appendingPathComponent("b.txt")
        try Data("A".utf8).write(to: fileA)
        try Data("B".utf8).write(to: fileB)
        let itemA = ClipboardItem(type: .files, text: fileA.path, detail: "Copied file",
                                  fileIDs: try XCTUnwrap(ClipboardItem.identities(of: [fileA.path])))
        let itemB = ClipboardItem(type: .files, text: fileB.path, detail: "Copied file",
                                  fileIDs: try XCTUnwrap(ClipboardItem.identities(of: [fileB.path])))

        // Part A: same clip, check #1 is slow (and returns false/missing),
        // refresh launches check #2 which finishes fast (true/available), then
        // check #1 completes late. Check #1 must NOT overwrite check #2.
        let gated = GatedProbeDouble()
        let callCounter = OSAllocatedUnfairLock(initialState: 0)
        let firstEntered = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let firstFinished = DispatchSemaphore(value: 0)

        gated.setHandler(forPath: fileA.path) { _, _ in
            let n = callCounter.withLock { value -> Int in
                value += 1
                return value
            }
            if n == 1 {
                firstEntered.signal()
                releaseFirst.wait()
                defer { firstFinished.signal() }
                return false
            }
            return true
        }

        var liveItems: [ClipboardItem] = [itemA]
        let store = ClipAvailabilityStore(probe: gated.probe, currentItems: { liveItems })

        XCTAssertTrue(store.scheduleCheckIfNeeded(for: itemA))
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { firstEntered.wait(); c.resume() }
        }

        // Launch check #2 while check #1 is still blocked; check #2 completes first.
        store.refresh(for: itemA)
        try await waitUntil { store.status(for: itemA) == .available && store.inFlightCount == 0 }
        XCTAssertEqual(store.status(for: itemA), .available)

        // Now unblock stale check #1 (which returns false/.missing) and drain main actor.
        releaseFirst.signal()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { firstFinished.wait(); c.resume() }
        }
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(store.status(for: itemA), .available, "late stale check must never overwrite newer completion")

        // Part B: clip A removed / replaced in history by clip B while clip A's
        // slow check is still running. Late result for A must never touch B or
        // resurrect A in the cache.
        let enteredA2 = DispatchSemaphore(value: 0)
        let releaseA2 = DispatchSemaphore(value: 0)
        let finishedA2 = DispatchSemaphore(value: 0)
        gated.setHandler(forPath: fileA.path) { _, _ in
            enteredA2.signal()
            releaseA2.wait()
            defer { finishedA2.signal() }
            return false
        }

        store.refresh(for: itemA)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { enteredA2.wait(); c.resume() }
        }

        // History swaps: A removed, B takes its place at index 0.
        liveItems = [itemB]
        store.reconcile(with: liveItems)
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: itemB))
        try await waitUntil { store.status(for: itemB) == .available && store.inFlightCount == 0 }

        releaseA2.signal()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { finishedA2.wait(); c.resume() }
        }
        try await Task.sleep(for: .milliseconds(40))

        XCTAssertEqual(store.status(for: itemB), .available, "late result for removed clip A must never affect clip B")
        XCTAssertEqual(store.cachedCount, 1, "removed clip A must not be re-inserted into cache")
    }

    // MARK: - 5. Fresh capture at the same path (both rejectDuplicates modes)

    func testFreshCaptureAtSamePathClearsStaleMissingAndIgnoresLateOldCheck() async throws {
        for rejectDuplicates in [false, true] {
            let dir = try makeFolder()
            let file = dir.appendingPathComponent("report.txt")
            try Data("ORIGINAL".utf8).write(to: file)

            let defaults = TestDefaults.make().defaults
            defaults.set(rejectDuplicates, forKey: SettingsKey.rejectDuplicates)
            let board = TestDefaults.pasteboard()
            let gated = GatedProbeDouble()
            let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: gated.probe)
            let store = ClipAvailabilityStore(probe: gated.probe, currentItems: { [weak service] in service?.items ?? [] })

            let first = try await capture([file], service: service, board: board)
            let oldID = try XCTUnwrap(first.fileIDs?.first)

            // Replace the file on disk -> passive check caches `.missing`.
            try replace(file, in: dir)
            XCTAssertTrue(store.scheduleCheckIfNeeded(for: first))
            try await waitUntil { store.status(for: first) == .missing }

            // Start a slow check for the OLD identity that will finish late.
            let oldEntered = DispatchSemaphore(value: 0)
            let releaseOld = DispatchSemaphore(value: 0)
            let oldFinished = DispatchSemaphore(value: 0)
            gated.setHandler(forPath: file.path) { recorded, url in
                if recorded == oldID {
                    oldEntered.signal()
                    releaseOld.wait()
                    defer { oldFinished.signal() }
                    return false
                }
                return FileIdentity.matches(recorded, url)
            }
            store.refresh(for: first)
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async { oldEntered.wait(); c.resume() }
            }

            // Freshly capture the same path: keeps the same UUID, updates fileIDs.
            let fresh = try await capture([file], service: service, board: board)
            XCTAssertEqual(fresh.id, first.id, "fresh capture at same path reuses clip UUID (rejectDuplicates=\(rejectDuplicates))")
            XCTAssertNotEqual(fresh.fileIDs, first.fileIDs, "fresh capture records new file identity")
            store.reconcile(with: service.items)

            // Must NOT inherit the old `.missing` cache entry.
            XCTAssertEqual(store.status(for: fresh), .pending, "fresh capture starts neutral, not stale Missing")
            XCTAssertTrue(store.scheduleCheckIfNeeded(for: fresh))
            try await waitUntil { store.status(for: fresh) == .available }

            // Now let the slow check for the old identity complete with `.missing`.
            releaseOld.signal()
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async { oldFinished.wait(); c.resume() }
            }
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertEqual(store.status(for: fresh), .available,
                           "late old-identity failure must never mark fresh capture Missing (rejectDuplicates=\(rejectDuplicates))")
        }
    }

    // MARK: - 6. Cached success NEVER authorizes point-of-use actions

    func testCachedSuccessNeverAuthorizesActionsAfterFileReplacement() async throws {
        let dir = try makeFolder()
        let singleFile = dir.appendingPathComponent("single.txt")
        let groupFiles = ["g1.txt", "g2.txt"].map { dir.appendingPathComponent($0) }
        try Data("ORIGINAL SINGLE".utf8).write(to: singleFile)
        for f in groupFiles { try Data("ORIGINAL \(f.lastPathComponent)".utf8).write(to: f) }

        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        let single = try await capture([singleFile], service: service, board: board)
        let group = try await capture(groupFiles, service: service, board: board)

        let store = ClipAvailabilityStore(probe: service.fileProbe, ttl: 300,
                                          currentItems: { [weak service] in service?.items ?? [] })
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: single))
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: group))
        try await waitUntil { store.status(for: single) == .available && store.status(for: group) == .available }

        // Replace both the single file and one group member while the cache
        // still reports `.available` well inside TTL.
        try replace(singleFile, in: dir)
        try replace(groupFiles[1], in: dir)
        XCTAssertEqual(store.status(for: single), .available, "precondition: passive cache still holds stale .available")
        XCTAssertEqual(store.status(for: group), .available, "precondition: passive cache still holds stale .available")

        // 1. Copy must refuse both and leave the clipboard untouched.
        board.clearContents()
        board.setString("keep fixture", forType: .string)
        XCTAssertTrue(service.isMissing(single))
        XCTAssertTrue(service.isMissing(group))
        XCTAssertFalse(service.copyToClipboard(single), "cached .available must never authorize Copy")
        XCTAssertFalse(service.copyToClipboard(group), "cached .available must never authorize group Copy")
        XCTAssertEqual(board.string(forType: .string), "keep fixture")

        // 2. Single-file drag & group drag must refuse both.
        XCTAssertNil(single.verifiedFileURLs, "cached .available must never authorize single-file drag")
        let drag = TrayDragSource.SourceView()
        drag.url = groupFiles[0]
        drag.additionalURLs = [groupFiles[1]]
        drag.urlProvider = { service.items.first(where: { $0.id == group.id })?.verifiedFileURLs ?? [] }
        XCTAssertEqual(drag.actionURLs(), [], "cached .available must never authorize group drag")

        // 3. Quick Look / Share with Droppy / Nearby (`ClipShare.resolve`) must refuse both.
        XCTAssertEqual(ClipShare.resolve(single, in: service), .failure(.missing))
        XCTAssertEqual(ClipShare.resolve(group, in: service), .failure(.missing))

        // 4. Share… (`ClipShare.share`) with a live off-screen anchor must refuse both.
        let singleAnchor = makeOffscreenAnchor(for: single.id)
        let groupAnchor = makeOffscreenAnchor(for: group.id)
        var presented: [[URL]] = []
        XCTAssertEqual(ClipShare.share(single, in: service, anchor: singleAnchor) { urls, _ in presented.append(urls) },
                       .blocked(.missing))
        XCTAssertEqual(ClipShare.share(group, in: service, anchor: groupAnchor) { urls, _ in presented.append(urls) },
                       .blocked(.missing))
        XCTAssertEqual(presented, [], "picker must never open on cached .available after replacement")

        // 5. Save to Notes must refuse both.
        XCTAssertNil(NoteCapture.draft(clip: single))
        XCTAssertNil(NoteCapture.draft(clip: group))

        // 6. Recording the point-of-use failure flips passive UI state immediately.
        store.markMissingIfCurrent(single)
        store.markMissingIfCurrent(group)
        XCTAssertEqual(store.status(for: single), .missing)
        XCTAssertEqual(store.status(for: group), .missing)
    }

    // MARK: - 7. Text and image paths

    func testTextAndImagePathsStaySafeAndOffMainThread() async throws {
        let dir = try makeFolder()
        let imgURL = dir.appendingPathComponent("pic.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: imgURL)
        let imgIDs = try XCTUnwrap(ClipboardItem.identities(of: [imgURL.path]))

        let textClip = ClipboardItem(type: .all, text: "plain text", detail: "Copied text")
        let codeClip = ClipboardItem(type: .code, text: "func hello() {}", detail: "Copied text")
        let imgClip = ClipboardItem(type: .images, text: imgURL.path, detail: "Copied file", fileIDs: imgIDs)

        let slow = SlowProbeDouble(delay: 0.005)
        let store = ClipAvailabilityStore(probe: slow.probe, currentItems: { [textClip, codeClip, imgClip] })

        // Text and code clips never touch the filesystem probe.
        XCTAssertEqual(store.status(for: textClip), .available)
        XCTAssertEqual(store.status(for: codeClip), .available)
        XCTAssertFalse(store.scheduleCheckIfNeeded(for: textClip))
        XCTAssertFalse(store.scheduleCheckIfNeeded(for: codeClip))
        XCTAssertEqual(slow.snapshot().total, 0)

        // Image file clip checks off the main thread and catches replacement.
        XCTAssertEqual(store.status(for: imgClip), .pending)
        XCTAssertTrue(store.scheduleCheckIfNeeded(for: imgClip))
        try await waitUntil { store.status(for: imgClip) == .available }
        XCTAssertEqual(slow.snapshot().mainThread, 0)

        try replace(imgURL, in: dir)
        XCTAssertNil(imgClip.verifiedFileURLs)
        store.refresh(for: imgClip)
        try await waitUntil { store.status(for: imgClip) == .missing }
        XCTAssertEqual(slow.snapshot().mainThread, 0)
    }

    // MARK: - 8. Hosted IslandClipboardView end-to-end settle & no rescan

    func testHostedClipsViewResolvesPendingOffMainThreadWithoutRescanningOnRerender() async throws {
        let dir = try makeFolder()
        let okFile = dir.appendingPathComponent("ok.txt")
        let replacedFile = dir.appendingPathComponent("gone.txt")
        try Data("ok".utf8).write(to: okFile)
        try Data("orig".utf8).write(to: replacedFile)
        let okIDs = try XCTUnwrap(ClipboardItem.identities(of: [okFile.path]))
        let repIDs = try XCTUnwrap(ClipboardItem.identities(of: [replacedFile.path]))
        try replace(replacedFile, in: dir)

        let slow = SlowProbeDouble(delay: 0.01)
        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard(), fileProbe: slow.probe)
        let okItem = ClipboardItem(type: .files, text: okFile.path, detail: "Copied file", fileIDs: okIDs)
        let repItem = ClipboardItem(type: .files, text: replacedFile.path, detail: "Copied file", fileIDs: repIDs)
        let textItem = ClipboardItem(type: .all, text: "hello", detail: "Copied text")
        service.addItem(textItem)
        service.addItem(repItem)
        service.addItem(okItem)

        let store = ClipAvailabilityStore(probe: slow.probe, ttl: 60, currentItems: { [weak service] in service?.items ?? [] })
        let (window, hosting) = hostClips(service, availability: store, layout: "New clipboard")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        XCTAssertEqual(slow.snapshot().mainThread, 0)
        XCTAssertEqual(store.status(for: textItem), .available)
        XCTAssertEqual(store.status(for: okItem), .pending)
        XCTAssertEqual(store.status(for: repItem), .pending)

        // Yield the MainActor so SwiftUI `.task(id:)` runs and off-main-actor
        // checks complete and publish back to the main actor.
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline,
              !(store.status(for: okItem) == .available && store.status(for: repItem) == .missing) {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        XCTAssertEqual(store.status(for: okItem), .available)
        XCTAssertEqual(store.status(for: repItem), .missing)
        let settled = slow.snapshot()
        XCTAssertEqual(settled.mainThread, 0, "hosted view checks run strictly off the main thread")
        XCTAssertEqual(settled.maxPerPath, 1, "each visible file is scanned once")
        XCTAssertEqual(settled.uniquePaths, 2, "only the 2 file clips are scanned; text clip untouched")

        // Re-rendering the hosted view within TTL must not rescan.
        service.searchQuery = "ok"
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(slow.snapshot().total, settled.total, "re-render within TTL performs zero duplicate scans")
    }

    // MARK: - 9. Card preview type-based icons (no path-based icon loads)

    /// Verifies that `ClipFileIcon` resolves purely by filename extension
    /// without touching the path on disk (safe for pending, missing, or
    /// replaced files), stays bounded, and keeps hosted card render, scroll,
    /// and search fast while preserving labels and point-of-use identity gating.
    func testCardPreviewUsesTypeBasedIconsWithoutPathLookupsDuringRenderScrollOrSearch() async throws {
        ClipFileIcon.resetCacheForTesting()
        defer { ClipFileIcon.resetCacheForTesting() }

        // Pure extension-to-UTType resolution (never touches disk).
        let nonexistentPDF = "/nonexistent-clip-icon-\(UUID().uuidString)/Spec.PDF"
        let nonexistentUnknown = "/nonexistent-clip-icon-\(UUID().uuidString)/mystery.zzzunknown999"
        let nonexistentPlain = "/nonexistent-clip-icon-\(UUID().uuidString)/README"
        XCTAssertEqual(ClipFileIcon.contentType(forPath: nonexistentPDF), .pdf)
        XCTAssertEqual(ClipFileIcon.contentType(forPath: nonexistentUnknown), .data,
                       "dynamic/unknown extensions share the generic .data icon")
        XCTAssertEqual(ClipFileIcon.contentType(forPath: nonexistentPlain), .data)

        // Two distinct paths with the same extension (including nonexistent vs
        // real, or original vs replaced) return the exact same cached type icon.
        let pdfIconA = ClipFileIcon.icon(forPath: nonexistentPDF)
        let pdfIconB = ClipFileIcon.icon(forPath: "/another-nonexistent-\(UUID().uuidString)/other.pdf")
        XCTAssertGreaterThan(pdfIconA.size.width, 0)
        XCTAssertTrue(pdfIconA === pdfIconB, "same UTType hits the bounded type cache without touching disk")
        XCTAssertLessThanOrEqual(ClipFileIcon.cachedTypeCount, ClipFileIcon.maxCachedTypes)

        // Warm AppKit/SwiftUI hosting once.
        let warmService = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let (warmWindow, warmHosting) = hostClips(warmService, layout: "New clipboard")
        warmHosting.layoutSubtreeIfNeeded()
        warmWindow.displayIfNeeded()
        warmWindow.close()

        let dir = try makeFolder()
        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()

        // Gate passive checks so files stay `.pending` during initial hosted
        // render, scroll, and search.
        let gated = GatedProbeDouble()
        let releaseAll = DispatchSemaphore(value: 0)
        var gatedCount = 0

        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: gated.probe)
        let now = Date()
        var offset: TimeInterval = 0

        for i in 0..<4 {
            offset += 1
            service.addItem(ClipboardItem(type: .all, text: "Text clip \(i)", detail: "Copied text",
                                          date: now.addingTimeInterval(-offset)))
        }

        let extensions = ["pdf", "txt", "swift", "zip", "md", "json", "csv", ""]
        var replacedItems: [ClipboardItem] = []
        var untouchedItems: [ClipboardItem] = []
        for (idx, ext) in extensions.enumerated() {
            offset += 1
            let name = ext.isEmpty ? "plain-\(idx)" : "doc-\(idx).\(ext)"
            let url = dir.appendingPathComponent(name)
            try Data("file \(idx)".utf8).write(to: url)
            let ids = try XCTUnwrap(ClipboardItem.identities(of: [url.path]))
            let isReplaced = idx < 3
            if isReplaced {
                try replace(url, in: dir)
            }
            gated.setHandler(forPath: url.path) { recorded, u in
                releaseAll.wait()
                return FileIdentity.matches(recorded, u)
            }
            gatedCount += 1
            let item = ClipboardItem(type: .files, text: url.path, detail: "Copied file",
                                     date: now.addingTimeInterval(-offset), fileIDs: ids)
            service.addItem(item)
            if isReplaced { replacedItems.append(item) } else { untouchedItems.append(item) }
        }

        for g in 0..<6 {
            offset += 1
            let paths = (0..<2).map { m -> URL in dir.appendingPathComponent("grp-\(g)-\(m).txt") }
            for u in paths { try Data("g".utf8).write(to: u) }
            let ids = try XCTUnwrap(ClipboardItem.identities(of: paths.map(\.path)))
            for u in paths {
                gated.setHandler(forPath: u.path) { recorded, url in
                    releaseAll.wait()
                    return FileIdentity.matches(recorded, url)
                }
                gatedCount += 1
            }
            service.addItem(ClipboardItem(type: .files, text: paths[0].path, detail: "2 files",
                                          date: now.addingTimeInterval(-offset),
                                          filePaths: paths.map(\.path), fileIDs: ids))
        }

        var released = false
        func releaseGate() {
            guard !released else { return }
            released = true
            for _ in 0..<(gatedCount * 2) { releaseAll.signal() }
        }
        defer { releaseGate() }

        let store = ClipAvailabilityStore(probe: gated.probe, currentItems: { [weak service] in service?.items ?? [] })

        // 1. Hosted card render (18 clips, all file clips `.pending`, 3 replaced).
        let t0 = CFAbsoluteTimeGetCurrent()
        let (window, hosting) = hostClips(service, availability: store, layout: "New clipboard")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let renderMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000

        // 2. Scroll through the hosted 18-clip grid.
        let t1 = CFAbsoluteTimeGetCurrent()
        scrollThrough(hosting: hosting, window: window)
        let scrollMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000

        // 3. Search narrow + clear re-render.
        let t2 = CFAbsoluteTimeGetCurrent()
        service.searchQuery = "doc-"
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let searchMs = (CFAbsoluteTimeGetCurrent() - t2) * 1000

        print(String(
            format: "CLIP_ICON_AFTER render=%.1fms scroll=%.1fms search=%.1fms cachedTypes=%d mainProbe=%d",
            renderMs, scrollMs, searchMs, ClipFileIcon.cachedTypeCount, gated.counts().mainThread
        ))

        XCTAssertEqual(gated.counts().mainThread, 0, "hosted render/scroll/search never run identity reads on main thread")
        XCTAssertLessThan(renderMs, 250, "hosted card render stays fast with type-based icons")
        XCTAssertLessThan(scrollMs, 250, "hosted card scroll stays fast with type-based icons")
        XCTAssertLessThan(searchMs, 250, "hosted card search stays fast with type-based icons")

        // Card layout and labels remain intact.
        XCTAssertGreaterThan(hosting.bounds.width, 0)
        XCTAssertGreaterThan(hosting.bounds.height, 0)
        XCTAssertEqual(ClipKind.of(replacedItems[0]).label, "File")
        XCTAssertEqual(replacedItems[0].previewText, "doc-0.pdf")

        // Release passive checks and verify point-of-use gating still refuses replaced files.
        releaseGate()
        let anchor = makeOffscreenAnchor(for: replacedItems[0].id)
        var presented: [[URL]] = []
        board.clearContents()
        board.setString("keep fixture", forType: .string)
        XCTAssertFalse(service.copyToClipboard(replacedItems[0]), "replaced file is still refused on Copy")
        XCTAssertEqual(board.string(forType: .string), "keep fixture")
        XCTAssertNil(replacedItems[0].verifiedFileURLs, "replaced file is still refused on drag/Quick Look")
        XCTAssertEqual(ClipShare.share(replacedItems[0], in: service, anchor: anchor) { urls, _ in presented.append(urls) },
                       .blocked(.missing))
        XCTAssertEqual(presented, [])

        // Untouched file still passes point-of-use verification.
        XCTAssertNotNil(untouchedItems[0].verifiedFileURLs)

        store.cancelAll()
        window.close()
    }

    // MARK: - 10. Source app icon lookup deduplication (card + Classic list)

    /// Measures and guards `IslandClipboardView.sourceIcon` across hosted Card
    /// and Classic list render, scroll, and search with repeated installed and
    /// unknown bundle IDs plus a deterministic slow resolver.
    func testSourceIconsDeduplicateByBundleIDAcrossCardAndClassicSearchScrollAndRerender() throws {
        // Warm AppKit/SwiftUI hosting once.
        let warmService = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let (warmWindow, warmHosting) = hostClips(warmService, layout: "New clipboard", showSource: false)
        warmHosting.layoutSubtreeIfNeeded()
        warmWindow.displayIfNeeded()
        warmWindow.close()

        final class SlowSourceIconDouble {
            let delay: TimeInterval
            let installed: Set<String>
            private let stub = NSImage(size: NSSize(width: 16, height: 16))
            private(set) var totalCalls = 0
            private(set) var offMainCalls = 0
            private(set) var callsByBundle: [String: Int] = [:]

            init(delay: TimeInterval, installed: Set<String>) {
                self.delay = delay
                self.installed = installed
            }

            func reset() {
                totalCalls = 0
                offMainCalls = 0
                callsByBundle = [:]
            }

            func resolve(_ bundleID: String) -> NSImage? {
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                if !Thread.isMainThread { offMainCalls += 1 }
                totalCalls += 1
                callsByBundle[bundleID, default: 0] += 1
                return installed.contains(bundleID) ? stub : nil
            }

            var maxPerBundle: Int { callsByBundle.values.max() ?? 0 }
        }

        let installedIDs = ["com.apple.Safari", "com.apple.Terminal", "com.apple.finder", "com.apple.TextEdit"]
        let unknownIDs = ["com.example.uninstalled.one", "com.example.uninstalled.two"]
        let offscreenOnlyID = "com.example.offscreen.only"
        let allRepeatedIDs = installedIDs + unknownIDs

        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let now = Date()
        // Oldest items (at the bottom of the list, offscreen initially) carry `offscreenOnlyID`.
        for i in 0..<6 {
            service.addItem(ClipboardItem(type: .all, text: "Bottom clip \(i)", detail: "Copied text",
                                          date: now.addingTimeInterval(-Double(100 + i)),
                                          sourceBundleID: offscreenOnlyID))
        }
        // Top 24 clips repeat the 4 installed + 2 unknown bundle IDs (plus 2 nil-source clips).
        for i in (0..<24).reversed() {
            let bundle: String? = (i == 10 || i == 20) ? nil : allRepeatedIDs[i % allRepeatedIDs.count]
            let tag = i % 3 == 0 ? "alpha" : "beta"
            service.addItem(ClipboardItem(type: .all, text: "\(tag) snippet \(i)", detail: "Copied text",
                                          date: now.addingTimeInterval(-Double(i + 1)),
                                          sourceBundleID: bundle))
        }

        // 1. Badges OFF must never resolve any bundle ID.
        let offDouble = SlowSourceIconDouble(delay: 0.01, installed: Set(installedIDs))
        let offCache = ClipSourceIconCache(resolver: { offDouble.resolve($0) }, notificationCenter: nil)
        let (offW, offH) = hostClips(service, sourceIcons: offCache, layout: "New clipboard", showSource: false)
        offH.layoutSubtreeIfNeeded(); offW.displayIfNeeded()
        scrollThrough(hosting: offH, window: offW)
        offW.close()
        XCTAssertEqual(offDouble.totalCalls, 0, "badges off must perform zero source-icon lookups")

        // 2. Hosted Card Grid ("New clipboard") with badges ON.
        let cardDouble = SlowSourceIconDouble(delay: 0.01, installed: Set(installedIDs))
        let cardCache = ClipSourceIconCache(resolver: { cardDouble.resolve($0) }, notificationCenter: nil)
        let t0 = CFAbsoluteTimeGetCurrent()
        let (cardW, cardH) = hostClips(service, sourceIcons: cardCache, layout: "New clipboard", showSource: true)
        cardH.layoutSubtreeIfNeeded(); cardW.displayIfNeeded()
        let cardRenderMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let cardRenderCalls = cardDouble.totalCalls
        let cardRenderMax = cardDouble.maxPerBundle
        let cardOffscreenBeforeScroll = cardDouble.callsByBundle[offscreenOnlyID, default: 0]

        let t1 = CFAbsoluteTimeGetCurrent()
        scrollThrough(hosting: cardH, window: cardW)
        let cardScrollMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        let cardAfterScrollCalls = cardDouble.totalCalls

        let t2 = CFAbsoluteTimeGetCurrent()
        service.searchQuery = "alpha"
        cardH.layoutSubtreeIfNeeded(); cardW.displayIfNeeded()
        service.searchQuery = ""
        cardH.layoutSubtreeIfNeeded(); cardW.displayIfNeeded()
        let cardSearchMs = (CFAbsoluteTimeGetCurrent() - t2) * 1000
        let cardTotalCalls = cardDouble.totalCalls
        let cardMaxPerBundle = cardDouble.maxPerBundle
        cardW.close()

        // 3. Hosted Classic List ("Classic") with badges ON.
        let listDouble = SlowSourceIconDouble(delay: 0.01, installed: Set(installedIDs))
        let listCache = ClipSourceIconCache(resolver: { listDouble.resolve($0) }, notificationCenter: nil)
        let t3 = CFAbsoluteTimeGetCurrent()
        let (listW, listH) = hostClips(service, sourceIcons: listCache, layout: "Classic", showSource: true)
        listH.layoutSubtreeIfNeeded(); listW.displayIfNeeded()
        let listRenderMs = (CFAbsoluteTimeGetCurrent() - t3) * 1000
        let listRenderCalls = listDouble.totalCalls
        let listOffscreenBeforeScroll = listDouble.callsByBundle[offscreenOnlyID, default: 0]

        let t4 = CFAbsoluteTimeGetCurrent()
        scrollThrough(hosting: listH, window: listW)
        let listScrollMs = (CFAbsoluteTimeGetCurrent() - t4) * 1000
        let listAfterScrollCalls = listDouble.totalCalls

        let t5 = CFAbsoluteTimeGetCurrent()
        service.searchQuery = "alpha"
        listH.layoutSubtreeIfNeeded(); listW.displayIfNeeded()
        service.searchQuery = ""
        listH.layoutSubtreeIfNeeded(); listW.displayIfNeeded()
        let listSearchMs = (CFAbsoluteTimeGetCurrent() - t5) * 1000
        let listTotalCalls = listDouble.totalCalls
        let listMaxPerBundle = listDouble.maxPerBundle
        listW.close()

        print(String(
            format: "CLIP_SOURCE_ICON_BENCH card(render=%.1fms/%dcalls/max%d/offscreen=%d scroll=%.1fms/+%d search=%.1fms/+%d total=%d max=%d) list(render=%.1fms/%dcalls/offscreen=%d scroll=%.1fms/+%d search=%.1fms/+%d total=%d max=%d)",
            cardRenderMs, cardRenderCalls, cardRenderMax, cardOffscreenBeforeScroll,
            cardScrollMs, cardAfterScrollCalls - cardRenderCalls,
            cardSearchMs, cardTotalCalls - cardAfterScrollCalls, cardTotalCalls, cardMaxPerBundle,
            listRenderMs, listRenderCalls, listOffscreenBeforeScroll,
            listScrollMs, listAfterScrollCalls - listRenderCalls,
            listSearchMs, listTotalCalls - listAfterScrollCalls, listTotalCalls, listMaxPerBundle
        ))

        XCTAssertEqual(cardDouble.offMainCalls, 0, "source icon resolution must stay on the main actor")
        XCTAssertEqual(listDouble.offMainCalls, 0, "source icon resolution must stay on the main actor")
        XCTAssertEqual(cardOffscreenBeforeScroll, 0, "card layout must not resolve offscreen bundle IDs")
        XCTAssertEqual(listOffscreenBeforeScroll, 0, "Classic list layout must not resolve offscreen bundle IDs")
        XCTAssertLessThanOrEqual(cardMaxPerBundle, 1, "card layout must resolve each bundle ID at most once across render/scroll/search")
        XCTAssertLessThanOrEqual(listMaxPerBundle, 1, "Classic list must resolve each bundle ID at most once across render/scroll/search")
        XCTAssertLessThanOrEqual(cardTotalCalls, allRepeatedIDs.count + 1)
        XCTAssertLessThanOrEqual(listTotalCalls, allRepeatedIDs.count + 1)
        XCTAssertLessThan(cardSearchMs, 150, "card search re-render must not stall on repeated source-icon lookups")
        XCTAssertLessThan(listSearchMs, 150, "Classic list search re-render must not stall on repeated source-icon lookups")
    }

    /// Verifies live installed/missing app resolution, bounded LRU eviction,
    /// separate hit/miss TTLs, and workspace launch/mount invalidation with
    /// clean observer teardown.
    func testSourceIconCacheBoundsTTLAndInvalidationForMissingReinstalledAndInstalledApps() async throws {
        // Real installed app + real missing app via live NSWorkspace path.
        let liveCache = ClipSourceIconCache(notificationCenter: nil)
        let finderIcon = liveCache.icon(forBundleID: "com.apple.finder")
        XCTAssertNotNil(finderIcon, "installed system app resolves its badge icon")
        XCTAssertGreaterThan(finderIcon?.size.width ?? 0, 0)
        XCTAssertNil(liveCache.icon(forBundleID: "com.example.definitely-missing-\(UUID().uuidString)"),
                     "missing app degrades harmlessly to nil")
        XCTAssertNil(liveCache.icon(forBundleID: nil))
        XCTAssertNil(liveCache.icon(forBundleID: "   "))

        // Bounded LRU cache, TTL expiry, and workspace invalidation.
        var clock = Date(timeIntervalSinceReferenceDate: 10_000)
        var installed: Set<String> = ["app.a", "app.b", "app.c", "app.d"]
        var calls: [String: Int] = [:]
        let stub = NSImage(size: NSSize(width: 16, height: 16))
        let center = NotificationCenter()

        let cache = ClipSourceIconCache(
            resolver: { id in
                calls[id, default: 0] += 1
                return installed.contains(id) ? stub : nil
            },
            maxEntries: 3,
            hitTTL: 300,
            missTTL: 30,
            now: { clock },
            notificationCenter: center
        )

        // LRU cap at maxEntries = 3.
        XCTAssertNotNil(cache.icon(forBundleID: "app.a"))
        XCTAssertNotNil(cache.icon(forBundleID: "app.b"))
        XCTAssertNotNil(cache.icon(forBundleID: "app.c"))
        // Touch app.a so app.b becomes least recently used.
        XCTAssertNotNil(cache.icon(forBundleID: "app.a"))
        XCTAssertEqual(calls["app.a"], 1)
        XCTAssertNotNil(cache.icon(forBundleID: "app.d"))
        XCTAssertEqual(cache.cachedCount, 3)
        // app.b was evicted, so asking for it again resolves once more.
        XCTAssertNotNil(cache.icon(forBundleID: "app.b"))
        XCTAssertEqual(calls["app.b"], 2)

        // Missing app is negatively cached for missTTL (30s), then expires.
        XCTAssertNil(cache.icon(forBundleID: "app.reinstalled"))
        XCTAssertNil(cache.icon(forBundleID: "app.reinstalled"))
        XCTAssertEqual(calls["app.reinstalled"], 1, "negative lookup is deduplicated within missTTL")

        // Simulate reinstalling and launching the app while Clips observes workspace.
        cache.startObserving()
        XCTAssertTrue(cache.isObservingWorkspace)
        let revBeforeLaunch = cache.revision
        installed.insert("app.reinstalled")
        center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil,
                    userInfo: ["bundleID": "app.reinstalled"])
        try await waitUntil { cache.revision > revBeforeLaunch }
        XCTAssertNotNil(cache.icon(forBundleID: "app.reinstalled"),
                        "launch notification invalidates cached miss immediately")
        XCTAssertEqual(calls["app.reinstalled"], 2)

        // Mount notification clears cached misses without evicting installed hits.
        XCTAssertNil(cache.icon(forBundleID: "app.onvolume"))
        XCTAssertEqual(calls["app.onvolume"], 1)
        let hitCallsBeforeMount = calls["app.reinstalled"] ?? 0
        let revBeforeMount = cache.revision
        installed.insert("app.onvolume")
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        try await waitUntil { cache.revision > revBeforeMount }
        XCTAssertNotNil(cache.icon(forBundleID: "app.onvolume"))
        XCTAssertEqual(calls["app.onvolume"], 2)
        XCTAssertNotNil(cache.icon(forBundleID: "app.reinstalled"))
        XCTAssertEqual(calls["app.reinstalled"], hitCallsBeforeMount, "mount invalidation preserves installed hits")

        // Missing TTL fallback when an app is installed silently without launch/mount.
        cache.stopObserving()
        XCTAssertFalse(cache.isObservingWorkspace)
        XCTAssertNil(cache.icon(forBundleID: "app.silent"))
        XCTAssertEqual(calls["app.silent"], 1)
        installed.insert("app.silent")
        clock = clock.addingTimeInterval(31)
        XCTAssertNotNil(cache.icon(forBundleID: "app.silent"), "expired missTTL picks up silently installed app")
        XCTAssertEqual(calls["app.silent"], 2)

        // Hit TTL expiry picks up an app uninstalled silently.
        installed.remove("app.silent")
        clock = clock.addingTimeInterval(301)
        XCTAssertNil(cache.icon(forBundleID: "app.silent"), "expired hitTTL clears silently uninstalled app")
        XCTAssertEqual(calls["app.silent"], 3)
    }

    // MARK: - 11. Card footer isDirectory & clipMenu NearbyShare render isolation

    /// Measures and guards the last two synchronous main-thread checks in
    /// `IslandClipboardView`: `cardFooter`'s `isDirectory` stat and
    /// `clipMenu`'s per-card `NearbyShare.canShare(urls)` check.
    func testCardFooterAndMenuDoNotRunMainThreadDirectoryStatsOrPerCardAirDropChecks() async throws {
        let warmService = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let (warmWindow, warmHosting) = hostClips(warmService, layout: "New clipboard", showSource: false)
        warmHosting.layoutSubtreeIfNeeded()
        warmWindow.displayIfNeeded()
        warmWindow.close()

        final class DirAndNearbyDouble: @unchecked Sendable {
            private let lock = NSLock()
            let dirDelay: TimeInterval
            let nearbyDelay: TimeInterval
            private(set) var dirCalls = 0
            private(set) var dirMainCalls = 0
            private(set) var dirPaths: [String] = []
            private(set) var nearbyCalls = 0

            init(dirDelay: TimeInterval, nearbyDelay: TimeInterval) {
                self.dirDelay = dirDelay
                self.nearbyDelay = nearbyDelay
            }

            func snapshot() -> (dir: Int, dirMain: Int, dirPaths: [String], nearby: Int) {
                lock.lock()
                defer { lock.unlock() }
                return (dirCalls, dirMainCalls, dirPaths, nearbyCalls)
            }

            func checkDir(_ path: String) -> Bool {
                if dirDelay > 0 { Thread.sleep(forTimeInterval: dirDelay) }
                let onMain = Thread.isMainThread
                lock.lock()
                dirCalls += 1
                if onMain { dirMainCalls += 1 }
                dirPaths.append(path)
                lock.unlock()
                return ClipFileProbe.liveIsDirectory(path)
            }

            func checkNearby() -> Bool {
                if nearbyDelay > 0 { Thread.sleep(forTimeInterval: nearbyDelay) }
                lock.lock()
                nearbyCalls += 1
                lock.unlock()
                return true
            }
        }

        let dir = try makeFolder()
        let folderClipURL = dir.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: folderClipURL, withIntermediateDirectories: true)

        // A file clip later replaced by an impostor directory at the same path
        // must never be statted as a directory or labeled "Folder".
        let swappedURL = dir.appendingPathComponent("notes")
        try Data("original file".utf8).write(to: swappedURL)
        let swappedIDs = try XCTUnwrap(ClipboardItem.identities(of: [swappedURL.path]))
        try FileManager.default.removeItem(at: swappedURL)
        try FileManager.default.createDirectory(at: swappedURL, withIntermediateDirectories: true)

        // Text-only Clips view must never invoke NearbyShare capability at all.
        let textOnlyDouble = DirAndNearbyDouble(dirDelay: 0.01, nearbyDelay: 0.005)
        let textService = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        textService.addItem(ClipboardItem(type: .all, text: "just text", detail: "Copied text"))
        let (tw, th) = hostClips(textService, nearbyCapability: ClipNearbyCapability { textOnlyDouble.checkNearby() },
                                 layout: "New clipboard", showSource: false)
        th.layoutSubtreeIfNeeded(); tw.displayIfNeeded()
        tw.close()
        XCTAssertEqual(textOnlyDouble.snapshot().nearby, 0, "text-only Clips must not query AirDrop capability")

        final class Gate: @unchecked Sendable {
            private let condition = NSCondition()
            private var open = false
            func wait() {
                condition.lock()
                while !open { condition.wait() }
                condition.unlock()
            }
            func release() {
                condition.lock()
                open = true
                condition.broadcast()
                condition.unlock()
            }
        }

        let double = DirAndNearbyDouble(dirDelay: 0.01, nearbyDelay: 0.005)
        let gate = Gate()
        let probe = ClipFileProbe(
            matchesIdentity: { recorded, url in
                gate.wait()
                return FileIdentity.matches(recorded, url)
            },
            fileExists: { path in
                gate.wait()
                return FileManager.default.fileExists(atPath: path)
            },
            isDirectory: { double.checkDir($0) }
        )

        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard(), fileProbe: probe)
        let now = Date()
        // 1 real folder + 1 file replaced by an impostor folder + 7 single files + 3 groups (all `.pending` while gated).
        let folderItem = ClipboardItem(type: .files, text: folderClipURL.path, detail: "Added file",
                                       date: now.addingTimeInterval(-1),
                                       fileIDs: try XCTUnwrap(ClipboardItem.identities(of: [folderClipURL.path])))
        let swappedItem = ClipboardItem(type: .files, text: swappedURL.path, detail: "Copied file",
                                        date: now.addingTimeInterval(-1.5), fileIDs: swappedIDs)
        service.addItem(folderItem)
        service.addItem(swappedItem)
        for i in 0..<7 {
            let file = dir.appendingPathComponent("item-\(i).pdf")
            try Data("pdf \(i)".utf8).write(to: file)
            service.addItem(ClipboardItem(type: .files, text: file.path, detail: "Copied file",
                                          date: now.addingTimeInterval(-Double(i + 2)),
                                          fileIDs: try XCTUnwrap(ClipboardItem.identities(of: [file.path]))))
        }
        for g in 0..<3 {
            let files = (0..<2).map { dir.appendingPathComponent("grp-\(g)-\($0).txt") }
            for f in files { try Data("g".utf8).write(to: f) }
            service.addItem(ClipboardItem(type: .files, text: files[0].path, detail: "2 files",
                                          date: now.addingTimeInterval(-Double(g + 20)),
                                          filePaths: files.map(\.path),
                                          fileIDs: try XCTUnwrap(ClipboardItem.identities(of: files.map(\.path)))))
        }
        defer { gate.release() }

        let store = ClipAvailabilityStore(probe: probe, currentItems: { [weak service] in service?.items ?? [] })
        let nearby = ClipNearbyCapability { double.checkNearby() }
        let t0 = CFAbsoluteTimeGetCurrent()
        let (window, hosting) = hostClips(service, availability: store, nearbyCapability: nearby,
                                          layout: "New clipboard", showSource: false)
        hosting.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        let renderMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let afterRender = double.snapshot()

        let t1 = CFAbsoluteTimeGetCurrent()
        scrollThrough(hosting: hosting, window: window)
        service.searchQuery = "item-"
        hosting.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        let scrollSearchMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        let afterAll = double.snapshot()

        print(String(
            format: "CLIP_FOOTER_MENU_BENCH render=%.1fms (dir=%d/main=%d nearby=%d) scrollSearch=%.1fms (totalDir=%d/main=%d totalNearby=%d)",
            renderMs, afterRender.dir, afterRender.dirMain, afterRender.nearby,
            scrollSearchMs, afterAll.dir, afterAll.dirMain, afterAll.nearby
        ))

        XCTAssertEqual(afterAll.dirMain, 0, "cardFooter must never run FileManager isDirectory stats on the main thread")
        XCTAssertEqual(afterAll.dir, 0, "pending clips must not run isDirectory stats during render/scroll/search")
        XCTAssertLessThanOrEqual(afterAll.nearby, 1, "clipMenu checks AirDrop capability at most once per mount")
        XCTAssertEqual(ClipKind.fileKind(forPath: folderItem.text, isDirectory: store.isDirectory(for: folderItem)), "File",
                       "pending folder shows neutral File label until verified off main thread")

        // Close hosted view, cancel queued render tasks, release gate, and verify
        // folder detection runs off-main-actor ONLY for verified clips (never for
        // the impostor directory at swappedURL).
        window.close()
        store.cancelAll()
        gate.release()
        _ = store.scheduleCheckIfNeeded(for: folderItem)
        _ = store.scheduleCheckIfNeeded(for: swappedItem)
        try await waitUntil {
            store.status(for: folderItem) == .available && store.status(for: swappedItem) == .missing
        }
        let afterSettle = double.snapshot()
        XCTAssertEqual(afterSettle.dirMain, 0, "directory check runs strictly off the main thread")
        XCTAssertTrue(store.isDirectory(for: folderItem))
        XCTAssertEqual(ClipKind.fileKind(forPath: folderItem.text, isDirectory: store.isDirectory(for: folderItem)), "Folder")
        XCTAssertFalse(store.isDirectory(for: swappedItem), "impostor directory at a replaced path is never labeled Folder")
        XCTAssertFalse(afterSettle.dirPaths.contains(swappedURL.path), "failed identity skips isDirectory stat completely")
    }

    // MARK: - Helpers

    private func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipAvail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folders.append(dir)
        return dir
    }

    private func makeBatch(fileCount: Int, groupCount: Int, groupSize: Int, textCount: Int,
                           probe: ClipFileProbe) throws -> (ClipboardService, [ClipboardItem]) {
        let dir = try makeFolder()
        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: probe)

        var added: [ClipboardItem] = []
        let now = Date()
        var offset: TimeInterval = 0

        for i in 0..<textCount {
            offset += 1
            let item = ClipboardItem(type: .all, text: "Note snippet \(i)", detail: "Copied text",
                                     date: now.addingTimeInterval(-offset))
            service.addItem(item)
            added.append(item)
        }
        for i in 0..<fileCount {
            offset += 1
            let url = dir.appendingPathComponent("single-\(i).txt")
            try Data("single \(i)".utf8).write(to: url)
            let ids = try XCTUnwrap(ClipboardItem.identities(of: [url.path]))
            let item = ClipboardItem(type: .files, text: url.path, detail: "Copied file",
                                     date: now.addingTimeInterval(-offset), fileIDs: ids)
            service.addItem(item)
            added.append(item)
        }
        for g in 0..<groupCount {
            offset += 1
            var paths: [String] = []
            for m in 0..<groupSize {
                let url = dir.appendingPathComponent("group-\(g)-member-\(m).txt")
                try Data("group \(g) member \(m)".utf8).write(to: url)
                paths.append(url.path)
            }
            let ids = try XCTUnwrap(ClipboardItem.identities(of: paths))
            let item = ClipboardItem(type: .files, text: paths[0], detail: "\(paths.count) files",
                                     date: now.addingTimeInterval(-offset), filePaths: paths, fileIDs: ids)
            service.addItem(item)
            added.append(item)
        }
        return (service, added)
    }

    private func hostClips(_ service: ClipboardService, availability: ClipAvailabilityStore? = nil,
                           sourceIcons: ClipSourceIconCache? = nil,
                           nearbyCapability: ClipNearbyCapability? = nil,
                           layout: String, showSource: Bool? = nil) -> (NSWindow, NSHostingView<AnyView>) {
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let view = AnyView(
            IslandClipboardView(clipboard: service, island: IslandState(), availability: availability,
                                sourceIcons: sourceIcons, nearbyCapability: nearbyCapability,
                                layoutOverride: layout, showSourceOverride: showSource)
                .padding(18)
                .environment(\.colorScheme, .dark)
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func scrollThrough(hosting: NSView, window: NSWindow) {
        guard let scroll = findScrollView(in: hosting), let doc = scroll.documentView else { return }
        let maxY = max(0, doc.bounds.height - scroll.contentView.bounds.height)
        for frac in [0.33, 0.66, 1.0, 0.0] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY * frac))
            scroll.reflectScrolledClipView(scroll.contentView)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let found = findScrollView(in: child) { return found }
        }
        return nil
    }

    private func makeOffscreenAnchor(for id: UUID) -> ClipShare.AnchorView {
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 120, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let anchor = ClipShare.AnchorView(frame: NSRect(x: 0, y: 0, width: 108, height: 108))
        anchor.clipID = id
        window.contentView?.addSubview(anchor)
        window.orderFrontRegardless()
        windows.append(window)
        return anchor
    }

    private func capture(_ urls: [URL], service: ClipboardService, board: NSPasteboard) async throws -> ClipboardItem {
        board.clearContents()
        XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
        return try XCTUnwrap(service.items.first)
    }

    private func replace(_ url: URL, in dir: URL) throws {
        let away = dir.appendingPathComponent("Away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
        try Data("REPLACEMENT".utf8).write(to: url)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for passive availability check")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

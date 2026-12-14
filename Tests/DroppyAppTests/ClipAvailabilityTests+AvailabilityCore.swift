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
extension ClipAvailabilityTests {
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
        let t0 = LayoutTimer()
        let (window, hosting) = hostClips(service, availability: store, layout: "New clipboard")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let (renderMs, renderCPU) = t0.elapsed()
        let afterRender = slow.snapshot()

        // Scroll through the grid and force layout + display.
        let t1 = LayoutTimer()
        scrollThrough(hosting: hosting, window: window)
        let (scrollMs, scrollCPU) = t1.elapsed()
        let afterScroll = slow.snapshot()

        // Re-render via search narrow + clear.
        let t2 = LayoutTimer()
        service.searchQuery = "single"
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let (rerenderMs, rerenderCPU) = t2.elapsed()
        let afterRerender = slow.snapshot()

        // Classic row layout (LazyVStack of clipRow)
        let listStore = ClipAvailabilityStore(probe: slow.probe, currentItems: { [weak service] in service?.items ?? [] })
        let t3 = LayoutTimer()
        let (listWindow, listHosting) = hostClips(service, availability: listStore, layout: "Classic")
        listHosting.layoutSubtreeIfNeeded()
        listWindow.displayIfNeeded()
        scrollThrough(hosting: listHosting, window: listWindow)
        let (listMs, listCPU) = t3.elapsed()
        let afterList = slow.snapshot()

        print("CLIP_AVAIL_AFTER_CPU_MS render=\(renderCPU) scroll=\(scrollCPU) rerender=\(rerenderCPU) list=\(listCPU)")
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
        XCTAssertLessThan(renderCPU, PerfBudget.loadScaledMilliseconds(400), "card render should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(scrollCPU, PerfBudget.loadScaledMilliseconds(400), "card scroll should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(rerenderCPU, PerfBudget.loadScaledMilliseconds(400), "card re-render should not block on slow 50ms filesystem reads")
        XCTAssertLessThan(listCPU, PerfBudget.loadScaledMilliseconds(400), "list render+scroll should not block on slow 50ms filesystem reads")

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
}

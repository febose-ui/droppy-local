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
        let t0 = LayoutTimer()
        let (window, hosting) = hostClips(service, availability: store, layout: "New clipboard")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let (renderMs, renderCPU) = t0.elapsed()

        // 2. Scroll through the hosted 18-clip grid.
        let t1 = LayoutTimer()
        scrollThrough(hosting: hosting, window: window)
        let (scrollMs, scrollCPU) = t1.elapsed()

        // 3. Search narrow + clear re-render.
        let t2 = LayoutTimer()
        service.searchQuery = "doc-"
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        service.searchQuery = ""
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let (searchMs, searchCPU) = t2.elapsed()

        print("CLIP_ICON_AFTER_CPU_MS render=\(renderCPU) scroll=\(scrollCPU) search=\(searchCPU)")
        print(String(
            format: "CLIP_ICON_AFTER render=%.1fms scroll=%.1fms search=%.1fms cachedTypes=%d mainProbe=%d",
            renderMs, scrollMs, searchMs, ClipFileIcon.cachedTypeCount, gated.counts().mainThread
        ))

        XCTAssertEqual(gated.counts().mainThread, 0, "hosted render/scroll/search never run identity reads on main thread")
        XCTAssertLessThan(renderCPU, PerfBudget.loadScaledMilliseconds(250), "hosted card render stays fast with type-based icons")
        XCTAssertLessThan(scrollCPU, PerfBudget.loadScaledMilliseconds(250), "hosted card scroll stays fast with type-based icons")
        XCTAssertLessThan(searchCPU, PerfBudget.loadScaledMilliseconds(250), "hosted card search stays fast with type-based icons")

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

        let t2 = LayoutTimer()
        service.searchQuery = "alpha"
        cardH.layoutSubtreeIfNeeded(); cardW.displayIfNeeded()
        service.searchQuery = ""
        cardH.layoutSubtreeIfNeeded(); cardW.displayIfNeeded()
        let (cardSearchMs, cardSearchCPU) = t2.elapsed()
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

        let t5 = LayoutTimer()
        service.searchQuery = "alpha"
        listH.layoutSubtreeIfNeeded(); listW.displayIfNeeded()
        service.searchQuery = ""
        listH.layoutSubtreeIfNeeded(); listW.displayIfNeeded()
        let (listSearchMs, listSearchCPU) = t5.elapsed()
        let listTotalCalls = listDouble.totalCalls
        let listMaxPerBundle = listDouble.maxPerBundle
        listW.close()

        print("CLIP_SOURCE_ICON_BENCH_CPU_MS cardSearch=\(cardSearchCPU) listSearch=\(listSearchCPU)")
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
        XCTAssertLessThan(cardSearchCPU, 150, "card search re-render must not stall on repeated source-icon lookups")
        XCTAssertLessThan(listSearchCPU, 150, "Classic list search re-render must not stall on repeated source-icon lookups")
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
}

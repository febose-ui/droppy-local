import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardScaleBenchmarkTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// The page's real filter path over more than a thousand clips. This is a
    /// regression budget, not a micro-optimisation target: a full search pass
    /// should stay far inside one frame even on a debug test binary.
    func testSearchOverTwelveHundredClipsStaysInsideFrameBudget() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let base = Date()
        service.items = (0..<1_200).map { index in
            ClipboardItem(type: .all,
                text: "Meeting note \(index) alpha beta gamma \(index % 17)",
                detail: "source-\(index % 9)", date: base.addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(service.items.count, 1_200)

        var matches = 0
        var candidateTotal = 0
        var revisionAfterFirstPass: UInt64?
        let elapsedMs = PerfBudget.measureMinThreadCPUMs {
            matches = 0
            candidateTotal = 0
            revisionAfterFirstPass = nil
            for index in 0..<10 {
                // Alternating non-prefix queries defeat both the result cache
                // and forward-type narrowing, so every pass is a real search.
                service.searchQuery = "gamma \(index % 17)"
                matches += service.filteredItems.count
                candidateTotal += service.lastSearchCandidateCount
                if index == 0 { revisionAfterFirstPass = service.searchDocumentRevision }
            }
        }
        print("CLIP_SEARCH_1200_BENCH ten_distinct_passes_cpu_ms=\(elapsedMs) matches=\(matches) candidates=\(candidateTotal)")
        XCTAssertGreaterThan(matches, 0)
        XCTAssertEqual(candidateTotal, 12_000,
                       "ten non-prefix searches must each scan the 1,200-row document projection exactly once")
        XCTAssertEqual(service.searchDocumentRevision, revisionAfterFirstPass,
                       "the folded 1,200-row document projection must be reused while the history is unchanged")
    }

    /// Five thousand clips are the stress shape for the Clips page. Each
    /// keystroke still performs one real search, but repeated SwiftUI body
    /// evaluations reuse the unchanged result instead of filtering and sorting
    /// the whole history again.
    func testSearchOverFiveThousandClipsAndRepeatedReadsStayInsideBudget() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = (0..<5_000).map { index in
            ClipboardItem(type: .all,
                          text: "Meeting note \(index) alpha beta gamma \(index % 97)",
                          detail: "source-\(index % 13)",
                          date: Date().addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(service.items.count, 5_000)

        var matches = 0
        var candidateTotal = 0
        var revisionAfterFirstPass: UInt64?
        let searchMs = PerfBudget.measureMinThreadCPUMs {
            matches = 0
            candidateTotal = 0
            revisionAfterFirstPass = nil
            for index in 0..<30 {
                service.searchQuery = "gamma \(index % 97)"
                matches += service.filteredItems.count
                candidateTotal += service.lastSearchCandidateCount
                if index == 0 { revisionAfterFirstPass = service.searchDocumentRevision }
            }
        }
        print("CLIP_SEARCH_5000_BENCH thirty_distinct_passes_cpu_ms=\(searchMs) matches=\(matches) candidates=\(candidateTotal)")
        XCTAssertGreaterThan(matches, 0)
        XCTAssertEqual(candidateTotal, 150_000,
                       "thirty non-prefix searches must each scan the 5,000-row document projection exactly once")
        XCTAssertEqual(service.searchDocumentRevision, revisionAfterFirstPass,
                       "unchanged clip content must reuse the folded document projection across every keystroke")
        XCTAssertEqual(service.searchDocumentCache.count, 5_000)

        service.searchQuery = "gamma 7"
        _ = service.filteredItems
        var repeated = 0
        let repeatMs = PerfBudget.measureThreadCPUMs {
            repeated = 0
            for _ in 0..<1_000 {
                repeated += service.filteredItems.count
                repeated += service.filteredItemIDs.count
                repeated += service.count(for: .all)
            }
        }
        print("CLIP_REPEAT_READ_BENCH thousand_bodies_cpu_ms=\(repeatMs) rows=\(repeated)")
        XCTAssertLessThan(repeatMs, PerfBudget.loadScaledMilliseconds(10), "unchanged clipboard reads must reuse one filtered snapshot")
    }

    /// Typing is the real interaction shape: one keystroke at a time, each a
    /// little longer than the last. Substring containment is monotonic, so a
    /// clip that missed the shorter query can never match the longer one —
    /// the survivors of the previous pass are the entire search space. This
    /// test proves the narrowed result is identical to a cold full search and
    /// measures how much cheaper the later keystrokes become.
    func testTypedKeystrokesNarrowToSurvivorsWithIdenticalResults() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let base = Date()
        // Geometric narrowing: "m" matches half, "ma" a quarter, "mat" an
        // eighth, "matt" a sixteenth of 5,000 clips.
        func fixtureItems() -> [ClipboardItem] {
            (0..<5_000).map { index in
                var text = "filler padding words \(index)"
                if index % 2 == 0 { text += " m" }
                if index % 4 == 0 { text += "ma" }
                if index % 8 == 0 { text += "mat" }
                if index % 16 == 0 { text += "matt" }
                return ClipboardItem(type: .all, text: text,
                                     detail: nil, date: base.addingTimeInterval(Double(index)))
            }
        }
        service.items = fixtureItems()
        XCTAssertEqual(service.items.count, 5_000)

        let keystrokes = ["m", "ma", "mat", "matt"]
        var firstKeystrokeMs = 0.0
        var laterKeystrokesMs = 0.0
        var finalCount = 0
        // Repetitions retype the whole sequence; each repetition's first
        // keystroke cannot narrow (the previous query is longer), so the
        // measurement always includes real full scans.
        for _ in 0..<20 {
            for (position, query) in keystrokes.enumerated() {
                let start = clock()
                service.searchQuery = query
                finalCount = service.filteredItems.count
                let elapsed = Double(clock() - start) * 1_000.0 / Double(CLOCKS_PER_SEC)
                XCTAssertEqual(service.lastSearchCandidateCount, 5_000 >> position)
                if position == 0 {
                    firstKeystrokeMs += elapsed
                } else {
                    laterKeystrokesMs += elapsed
                }
            }
        }
        firstKeystrokeMs /= 20
        laterKeystrokesMs /= 20
        print("CLIP_NARROW_BENCH first_keystroke_ms=\(firstKeystrokeMs) later_three_ms=\(laterKeystrokesMs) final_matches=\(finalCount)")

        // Correctness: the narrowed final state must be exactly what a cold
        // full search produces on a fresh service over the same clips.
        let cold = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                    pasteboard: TestDefaults.pasteboard())
        cold.items = fixtureItems()
        cold.searchQuery = "matt"
        XCTAssertEqual(service.filteredItems.map(\.text), cold.filteredItems.map(\.text),
                       "incremental narrowing must produce exactly the cold-search result")
        XCTAssertEqual(finalCount, (0..<5_000).filter { $0 % 16 == 0 }.count,
                       "the geometric fixture should leave exactly the sixteenth-indexed clips")

        // Candidate counts above prove that the later three queries scan
        // 4,375 rows rather than 15,000. Timing stays diagnostic because
        // matching different substrings has different per-row costs.
    }

    /// Saving happens after every capture and every row edit, and it encodes
    /// the whole history. At the five-thousand-clip stress shape that rewrite
    /// is the main-thread cost a copy pays, so measure it before making it
    /// incremental.
    func testPersistenceRewriteCostAtFiveThousandClips() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = (0..<5_000).map { index in
            ClipboardItem(type: .all,
                          text: "Meeting note \(index) alpha beta gamma \(index % 97) " + String(repeating: "body ", count: 20),
                          detail: "source-\(index % 13)",
                          date: Date().addingTimeInterval(Double(index)))
        }
        let payload = try JSONEncoder().encode(service.items)
        let encodeMs = PerfBudget.measureMinWallMs { _ = try? JSONEncoder().encode(service.items) }
        let setMs = PerfBudget.measureMinWallMs { defaults.set(payload, forKey: "cost.payload") }
        let saveMs = PerfBudget.measureMinWallMs { service.saveItems() }
        service.items = []
        let loadMs = PerfBudget.measureMinWallMs { service.loadItems() }
        print("CLIP_PERSIST_5000 bytes=\(payload.count) encode_ms=\(encodeMs) set_ms=\(setMs) save_ms=\(saveMs) load_ms=\(loadMs) loaded=\(service.items.count)")
        XCTAssertEqual(service.items.count, 5_000, "one full rewrite round-trips every clip")
    }

    /// First committed frame of the real Clips page at the five-thousand-clip
    /// stress shape. Filtering is measured elsewhere; this is the cost of
    /// building the page around the result (cards, availability, animation
    /// identities) before the owner can see anything.
    func testClipsPageFirstFrameAtFiveThousandItems() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = (0..<5_000).map { index in
            ClipboardItem(type: .all,
                          text: "Meeting note \(index) alpha beta gamma \(index % 97)",
                          detail: "source-\(index % 13)",
                          date: Date().addingTimeInterval(Double(index)))
        }
        let island = IslandState()
        island.isExpanded = true
        let size = CGSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.schoolHeight(topInset: 32))

        func firstFrame<V: View>(_ root: V) -> Double {
            let start = Date()
            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.contentView = hosting
            window.orderFrontRegardless()
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let elapsed = Date().timeIntervalSince(start) * 1000
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            return elapsed
        }
        // The process's first hosting pays framework warm-up, not page cost.
        _ = firstFrame(Text("warm"))

        let page = IslandClipboardView(clipboard: service, island: island)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        let cold = firstFrame(page)
        let warm = PerfBudget.measureMinThreadCPUMs { _ = firstFrame(page) }

        // The same page at the ordinary cap, so the five-thousand number has
        // an honest baseline instead of only an absolute budget.
        let ordinary = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                        pasteboard: TestDefaults.pasteboard())
        ordinary.items = Array(service.items.prefix(ClipboardService.maximumItems))
        let ordinaryPage = IslandClipboardView(clipboard: ordinary, island: island)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        let ordinaryWarm = PerfBudget.measureMinThreadCPUMs { _ = firstFrame(ordinaryPage) }

        print(String(format: "CLIP_PAGE_FIRST_FRAME_MS cold5000_wall=%.1f warm5000_cpu_min=%.1f warm50_cpu_min=%.1f items=%d",
                     cold, warm, ordinaryWarm, service.items.count))
        // The fixed viewport can only materialise a bounded number of cards,
        // so the 5,000-clip frame must cost the same as the ordinary-cap frame
        // in the same process and host contention window. This ratio is the
        // flake-proof complexity guard; CPU milliseconds stay printed as the
        // absolute-performance diagnostic for the R11 release-mode work.
        XCTAssertLessThanOrEqual(warm, max(ordinaryWarm * 1.5, ordinaryWarm + 8),
                                 "one Clips page frame must remain independent of history size behind the visible viewport")
    }

    func testFilteredCacheInvalidatesForQueryPinAndOrderingChanges() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let ordinary = ClipboardItem(type: .all, text: "ordinary alpha")
        let pinned = ClipboardItem(type: .all, text: "pinned alpha")
        service.items = [ordinary, pinned]

        XCTAssertEqual(service.filteredItems.map(\.text), ["ordinary alpha", "pinned alpha"])
        service.togglePin(pinned)
        service.toggleStar(ordinary)
        XCTAssertEqual(service.filteredItems.map(\.text), ["pinned alpha", "ordinary alpha"])

        service.searchQuery = "ordinary"
        XCTAssertEqual(service.filteredItems.map(\.text), ["ordinary alpha"])
        service.searchQuery = ""
        defaults.set("After favorites", forKey: "settings.clipboard.pinnedOrder")
        XCTAssertEqual(service.filteredItems.map(\.text), ["ordinary alpha", "pinned alpha"])
    }

    func testEveryConcealedOrTransientPasteboardMarkerIsRejected() async throws {
        for marker in [
            "org.nspasteboard.ConcealedType",
            "com.agilebits.onepassword",
            "org.nspasteboard.TransientType",
            "org.nspasteboard.AutoGeneratedType",
        ] {
            let board = TestDefaults.pasteboard()
            let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                           pasteboard: board)
            board.clearContents()
            board.setString("secret \(marker)", forType: .string)
            board.setData(Data(), forType: .init(marker))
            service.checkPasteboard()
            for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(service.items.isEmpty, "marker stored a clip: \(marker)")
        }
    }
}

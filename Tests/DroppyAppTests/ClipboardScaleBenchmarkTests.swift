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
        for index in 0..<1_200 {
            service.recordCapture(ClipboardItem(type: .all,
                text: "Meeting note \(index) alpha beta gamma \(index % 17)",
                detail: "source-\(index % 9)", date: base.addingTimeInterval(Double(index))))
        }
        XCTAssertEqual(service.items.count, 1_200)

        service.searchQuery = "gamma 7"
        var matches = 0
        let elapsedMs = HostScaleCalibration.measureMinMs {
            for _ in 0..<100 { matches += service.filteredItems.count }
        }
        print("CLIP_SEARCH_1200_BENCH hundred_passes_ms=\(elapsedMs) matches=\(matches)")
        XCTAssertGreaterThan(matches, 0)
        XCTAssertLessThan(elapsedMs, HostScaleCalibration.budget(500), "100 full search passes over 1,200 clips must stay far below interaction latency")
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
        let searchMs = HostScaleCalibration.measureMinMs {
            matches = 0
            for index in 0..<30 {
                service.searchQuery = "gamma \(index % 97)"
                matches += service.filteredItems.count
            }
        }
        print("CLIP_SEARCH_5000_BENCH thirty_distinct_passes_ms=\(searchMs) matches=\(matches)")
        XCTAssertGreaterThan(matches, 0)
        XCTAssertLessThan(searchMs, HostScaleCalibration.budget(500), "30 distinct searches over 5,000 clips must stay far below interaction latency")

        service.searchQuery = "gamma 7"
        _ = service.filteredItems
        let repeatStarted = CFAbsoluteTimeGetCurrent()
        var repeated = 0
        for _ in 0..<1_000 {
            repeated += service.filteredItems.count
            repeated += service.filteredItemIDs.count
            repeated += service.count(for: .all)
        }
        let repeatMs = (CFAbsoluteTimeGetCurrent() - repeatStarted) * 1_000
        print("CLIP_REPEAT_READ_BENCH thousand_bodies_ms=\(repeatMs) rows=\(repeated)")
        XCTAssertLessThan(repeatMs, HostScaleCalibration.budget(100), "unchanged clipboard reads must reuse one filtered snapshot")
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

import XCTest
@testable import DroppyApp

@MainActor
final class ClipAvailabilityScaleTests: XCTestCase {
    /// Reconciliation runs on the main actor whenever Clips appears and whenever
    /// the history array changes. With a multi-thousand file library it must not
    /// allocate one `URL` and hash one full availability key per clip merely to
    /// discover that there is nothing stale to remove.
    func testReconcileOverFiveThousandFileClipsStaysCheap() async throws {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let items = (0..<5_000).map { index in
            ClipboardItem(
                type: .files,
                text: "/tmp/DroppyClipAvailabilityScale/folder-\(index % 37)/report-\(index).pdf",
                detail: "Added file",
                date: startOfDay.addingTimeInterval(Double(index)),
                filePaths: nil,
                fileIDs: ["identity-\(index)"]
            )
        }
        XCTAssertEqual(items.count, 5_000)

        // Initial Clips presentation has no cached or in-flight checks yet, so
        // reconciliation is definitionally a no-op. Measure it separately from
        // the populated-cache case: this is the first-open path the user feels.
        let emptyStore = ClipAvailabilityStore(probe: Self.instantProbe)
        let emptyMs = PerfBudget.measureMinThreadCPUMs {
            for _ in 0..<20 { emptyStore.reconcile(with: items) }
        }

        // A warm page can hold a bounded set of visible results. Reconciliation
        // still only has to compare those entries with matching clip IDs; it
        // must not inspect the whole history through expensive file URLs and
        // full content keys.
        let warmStore = ClipAvailabilityStore(probe: Self.instantProbe)
        for item in items.prefix(64) {
            XCTAssertTrue(warmStore.scheduleCheckIfNeeded(for: item))
        }
        for _ in 0..<400 where warmStore.cachedCount < 64 {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(warmStore.cachedCount, 64)
        let warmMs = PerfBudget.measureMinThreadCPUMs {
            for _ in 0..<20 { warmStore.reconcile(with: items) }
        }
        XCTAssertEqual(warmStore.cachedCount, 64, "a reconcile with unchanged history must not evict live entries")

        print(String(format: "CLIP_RECONCILE_5000_BENCH empty20_cpu_ms=%.3f warm20_cpu_ms=%.3f", emptyMs, warmMs))
        XCTAssertEqual(emptyStore.lastReconcileInspectedCount, 0,
                       "empty reconciliation is definitionally a no-op and must not inspect the history")
        // The bounded warm cache holds the first 64 visible clips. Once those
        // watched identities have been matched, reconcile exits instead of
        // walking the remaining 4,936 rows; this operation count cannot flake
        // under host contention the way a fractional-millisecond CPU guard can.
        XCTAssertEqual(warmStore.lastReconcileInspectedCount, 64,
                       "warm reconciliation must stop after the bounded watched rows, not scan all 5,000 clips")
        XCTAssertEqual(warmStore.cachedCount, 64,
                       "operation-count reconciliation must still preserve every live cache entry")
    }

    private static let instantProbe = ClipFileProbe(
        matchesIdentity: { _, _ in true },
        fileExists: { _ in true },
        isDirectory: { _ in false }
    )
}

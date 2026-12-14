import AppKit
import PDFKit
import XCTest
@testable import DroppyApp

/// Historical bug-fix regression properties and formal algebraic/geometric
/// invariant proofs across core Droppy modules.
final class BugHistoryAndInvariantProofsTests: XCTestCase {
    private struct SplitMix64 {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func int(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(next() % span)
        }

        mutating func bool() -> Bool { (next() & 1) == 1 }
    }

    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - 1. AppVisibilityGuard (b93f74d8d) — exhaustive state-space proof

    func testAppVisibilityGuardExhaustiveTruthTableProof() {
        for menuBar in [false, true] {
            for dock in [false, true] {
                let resolved = AppVisibilityGuard.resolved(menuBar: menuBar, dock: dock)
                // Invariant 1: Never leaves both user entry points disabled.
                XCTAssertTrue(resolved.menuBar || resolved.dock)
                // Invariant 2: Repair occurs iff both inputs were false, restoring menuBar without Dock.
                XCTAssertEqual(resolved.repaired, !menuBar && !dock)
                if resolved.repaired {
                    XCTAssertTrue(resolved.menuBar)
                    XCTAssertFalse(resolved.dock)
                } else {
                    XCTAssertEqual(resolved.menuBar, menuBar)
                    XCTAssertEqual(resolved.dock, dock)
                }
                // Invariant 3: Idempotency of resolved(_:_).
                let second = AppVisibilityGuard.resolved(menuBar: resolved.menuBar, dock: resolved.dock)
                XCTAssertFalse(second.repaired)
                XCTAssertEqual(second.menuBar, resolved.menuBar)
                XCTAssertEqual(second.dock, resolved.dock)

                // Invariant 4: Switching off either surface preserves reachability iff mayDisable allows it.
                XCTAssertEqual(
                    AppVisibilityGuard.mayDisable(.menuBar, menuBar: menuBar, dock: dock),
                    !AppVisibilityGuard.resolved(menuBar: false, dock: dock).repaired
                )
                XCTAssertEqual(
                    AppVisibilityGuard.mayDisable(.dock, menuBar: menuBar, dock: dock),
                    !AppVisibilityGuard.resolved(menuBar: menuBar, dock: false).repaired
                )
            }
        }
    }

    // MARK: - 2. NotchPanel.pointerHolds boundary & monotonicity invariants

    func testNotchPanelPointerHoldsBoundarySymmetryAndMonotonicity() {
        var rng = SplitMix64(seed: 0x001D_EA75)
        for _ in 0..<250 {
            let x = CGFloat(rng.int(in: -500...2500))
            let y = CGFloat(rng.int(in: -500...1500))
            let w = CGFloat(rng.int(in: 20...600))
            let h = CGFloat(rng.int(in: 20...400))
            let frame = NSRect(x: x, y: y, width: w, height: h)
            let m1 = CGFloat(rng.int(in: 0...20))
            let m2 = m1 + CGFloat(rng.int(in: 1...25))

            let area1 = frame.insetBy(dx: -m1, dy: -m1)
            // Inclusive on ALL 4 boundary edges (specifically fixes top-edge flicker)
            XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: area1.minX, y: area1.midY), frame: frame, margin: m1))
            XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: area1.maxX, y: area1.midY), frame: frame, margin: m1))
            XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: area1.midX, y: area1.minY), frame: frame, margin: m1))
            XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: area1.midX, y: area1.maxY), frame: frame, margin: m1))

            // Inverted frame standardization invariance
            let inverted = NSRect(x: x + w, y: y + h, width: -w, height: -h)
            let p = NSPoint(x: x + CGFloat(rng.int(in: -40...640)), y: y + CGFloat(rng.int(in: -40...440)))
            let holds1 = NotchPanel.pointerHolds(p, frame: frame, margin: m1)
            XCTAssertEqual(holds1, NotchPanel.pointerHolds(p, frame: inverted, margin: m1))
            // Monotonicity in margin: m2 >= m1 => holds(m1) => holds(m2)
            if holds1 {
                XCTAssertTrue(NotchPanel.pointerHolds(p, frame: frame, margin: m2))
            }
            // Outside strict epsilon beyond margin => false
            XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: area1.maxX + 0.5, y: area1.midY), frame: frame, margin: m1))
        }
    }

    // MARK: - 3. MarqueeSelection partition, disjointness & area-conservation proofs

    func testMarqueeSelectionPartitionAndAreaConservationProperties() {
        var rng = SplitMix64(seed: 0xCA97_04E1)
        // Degenerate zero-size display bounds produce empty dimming rects
        XCTAssertTrue(MarqueeSelection.dimmingRects(around: CGRect(x: 0, y: 0, width: 100, height: 100), in: .zero).isEmpty)

        for _ in 0..<250 {
            let bx = CGFloat(rng.int(in: -400...400))
            let by = CGFloat(rng.int(in: -400...400))
            let bw = CGFloat(rng.int(in: 50...1600))
            let bh = CGFloat(rng.int(in: 50...1000))
            let bounds = CGRect(x: bx, y: by, width: bw, height: bh)

            let start = CGPoint(x: bx + CGFloat(rng.int(in: -100...Int(bw) + 100)),
                                y: by + CGFloat(rng.int(in: -100...Int(bh) + 100)))
            let end = CGPoint(x: bx + CGFloat(rng.int(in: -100...Int(bw) + 100)),
                              y: by + CGFloat(rng.int(in: -100...Int(bh) + 100)))
            let confirmed = MarqueeSelection.confirmed(from: start, to: end, fullScreen: bounds)

            // Containment in display bounds when intersection is non-null
            if !confirmed.isNull {
                XCTAssertGreaterThanOrEqual(confirmed.minX, bounds.minX - 1e-6)
                XCTAssertGreaterThanOrEqual(confirmed.minY, bounds.minY - 1e-6)
                XCTAssertLessThanOrEqual(confirmed.maxX, bounds.maxX + 1e-6)
                XCTAssertLessThanOrEqual(confirmed.maxY, bounds.maxY + 1e-6)
            }

            let rects = MarqueeSelection.dimmingRects(around: confirmed, in: bounds)
            let clippedSel = confirmed.isNull ? CGRect.null : confirmed.intersection(bounds)
            let selArea: CGFloat = (clippedSel.isNull || clippedSel.isEmpty) ? 0 : clippedSel.width * clippedSel.height
            var dimArea: CGFloat = 0

            for i in rects.indices {
                let r = rects[i]
                XCTAssertFalse(r.isEmpty)
                XCTAssertTrue(bounds.contains(r), "Dim rect \(r) must stay inside \(bounds)")
                dimArea += r.width * r.height
                if selArea > 0 {
                    let overlapSel = r.intersection(clippedSel)
                    XCTAssertTrue(overlapSel.isNull || overlapSel.isEmpty, "Dim rect overlaps hole")
                }
                for j in (i + 1)..<rects.count {
                    let overlapPair = r.intersection(rects[j])
                    XCTAssertTrue(overlapPair.isNull || overlapPair.isEmpty, "Dim rects overlap each other")
                }
            }

            let totalArea = bounds.width * bounds.height
            XCTAssertEqual(dimArea + selArea, totalArea, accuracy: 1e-3, "Area must be strictly conserved")
        }
    }

    // MARK: - 4. NoteDateParser leap-day across century boundary 2100 (dot/droppy-note-leap-day-nov30)

    func testNoteDateParserCenturyLeapDayAndImpossibleDateInvariants() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!

        // 2096 -> 2100 (non-leap century!) -> 2104 (8 years lookahead)
        let after2096Leap = cal.date(from: DateComponents(year: 2096, month: 3, day: 1, hour: 9))!
        let parsed2104 = NoteDateParser.parse("renew license 29 feb", now: after2096Leap, calendar: cal)
        XCTAssertNotNil(parsed2104, "Yearless Feb 29 after 2096-03-01 must resolve to 2104-02-29 across non-leap 2100")
        if let due = parsed2104?.dueAt {
            let comps = cal.dateComponents([.year, .month, .day], from: due)
            XCTAssertEqual(comps.year, 2104)
            XCTAssertEqual(comps.month, 2)
            XCTAssertEqual(comps.day, 29)
        }

        // Impossible calendar dates must NEVER silently roll forward into March/next month
        for impossible in ["30 feb", "31 feb", "31 apr", "31 jun", "31 sep", "31 nov"] {
            XCTAssertNil(NoteDateParser.parse("task \(impossible)", now: after2096Leap, calendar: cal),
                         "Impossible date '\(impossible)' must return nil")
        }

        // Regression: English verbs/nouns matching short weekday tokens ("I sat the exam") never trigger date parse
        XCTAssertNil(NoteDateParser.parse("I sat the exam", now: after2096Leap, calendar: cal))
        XCTAssertNotNil(NoteDateParser.parse("I sat the exam sat", now: after2096Leap, calendar: cal))
    }

    // MARK: - 5. HomeworkBoard partition, ordering & header subtitle invariants (f0eba230e)

    func testHomeworkBoardPartitionOrderingAndSubtitleInvariants() {
        var rng = SplitMix64(seed: 0x0403_E001)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15, minute: 30))!

        for _ in 0..<150 {
            let n = rng.int(in: 0...25)
            let pending: [CalendarEntry] = (0..<n).map { i in
                let offsetHours = rng.int(in: -96...240)
                let start = now.addingTimeInterval(Double(offsetHours) * 3600)
                return CalendarEntry(id: "hw-\(i)", title: "Task \(rng.int(in: 0...9))", start: start, end: start,
                                     isAllDay: false, calendarName: "Canvas", colorHex: nil, location: nil, category: "canvas-homework")
            }

            let groups = HomeworkBoard.groups(pending, now: now, calendar: cal)
            // Partition invariant: total grouped count equals pending count
            XCTAssertEqual(groups.reduce(0) { $0 + $1.items.count }, pending.count)
            // Within every group, bucket matches key and order is non-decreasing by (start, title)
            for (bucket, items) in groups {
                XCTAssertFalse(items.isEmpty)
                for item in items {
                    XCTAssertEqual(HomeworkBoard.bucket(item.start, now: now, calendar: cal), bucket)
                }
                for j in 1..<items.count {
                    let lhs = items[j - 1], rhs = items[j]
                    XCTAssertTrue(lhs.start < rhs.start || (lhs.start == rhs.start && lhs.title <= rhs.title))
                }
            }

            // Count invariants: dueSoon & overdue are disjoint subsets of pending
            let overdue = HomeworkBoard.overdueCount(pending, now: now)
            let dueSoon = HomeworkBoard.dueSoonCount(pending, now: now, calendar: cal)
            let dueWeek = HomeworkBoard.dueThisWeek(pending, now: now, calendar: cal)
            XCTAssertLessThanOrEqual(overdue + dueSoon, pending.count)
            XCTAssertGreaterThanOrEqual(dueWeek, overdue)

            // Subtitle invariant (f0eba230e): never repeats "done" when overdue > 0
            let done = rng.int(in: 0...10)
            let sub = HomeworkBoard.headerSubtitle(pending: pending.count, overdue: overdue, done: done)
            XCTAssertEqual(sub.contains("\u{00B7}"), overdue == 0)
        }
    }

    // MARK: - 6. ClipboardService count-cap trim(protecting:) oracle & linear-log benchmark

    @MainActor
    func testClipboardCountTrimMatchesNaiveOracleAndProtectsBatch() {
        var rng = SplitMix64(seed: 0xC119_7813)
        let baseDate = Date(timeIntervalSince1970: 1_794_000_000)

        for trial in 0..<25 {
            let defaults = UserDefaults(suiteName: "test.trim.oracle.\(trial).\(UUID().uuidString)")!
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("trim-oracle-\(UUID().uuidString)")
            defer {
                try? FileManager.default.removeItem(at: tempDir)
                TestDefaults.removeAll()
            }
            let limit = rng.int(in: 2...8)
            defaults.set(limit, forKey: SettingsKey.historyLimit)
            let service = ClipboardService(startMonitoring: false, defaults: defaults, imagesDirectory: tempDir)

            let seedCount = rng.int(in: 4...18)
            var currentMaxDate = baseDate
            for i in 0..<seedCount {
                // Non-decreasing dates preserve newest-survival, while older stale captures must not evict newer ones.
                let step = Double(rng.int(in: 0...2)) * 10
                currentMaxDate = currentMaxDate.addingTimeInterval(step)
                let item = ClipboardItem(type: .code, text: "seed-\(trial)-\(i)-\(rng.next())",
                                         date: currentMaxDate, isPinned: rng.bool())
                service.addItem(item)
                XCTAssertEqual(service.items.compactMap { $0.date > currentMaxDate ? $0 : nil }.count, 0)
            }
            // Stale late capture invariant: an older capture cannot evict newer unpinned history.
            let stale = ClipboardItem(type: .code, text: "stale-\(trial)", date: baseDate.addingTimeInterval(-1000))
            let beforeStale = service.items.filter { !$0.isPinned }
            if service.items.count >= limit, !beforeStale.isEmpty {
                service.recordCapture(stale)
                XCTAssertFalse(service.items.contains(where: { $0.id == stale.id }),
                               "Late stale capture must never evict newer history")
            }

            // Capture pinned IDs before batch import; importTexts sets protecting = newly added IDs
            let pinnedBefore = Set(service.items.filter(\.isPinned).map(\.id))
            let importedTexts = (0..<rng.int(in: 3...10)).map { "import-\(trial)-\($0)-\(rng.next())" }
            let imported = service.importTexts(importedTexts)

            // Every pinned item survives
            for pid in pinnedBefore {
                XCTAssertTrue(service.items.contains(where: { $0.id == pid }), "Pinned clip evicted on trim")
            }
            // Newly imported batch survives even if import count > limit
            if imported > 0 {
                XCTAssertGreaterThanOrEqual(service.items.filter { $0.text.hasPrefix("import-\(trial)-") }.count, imported)
            }
            // Post-trim invariant: either items.count <= limit OR no evictable non-imported item remains
            let nonPinnedNonImported = service.items.filter { !$0.isPinned && !$0.text.hasPrefix("import-\(trial)-") }
            if service.items.count > limit {
                XCTAssertTrue(nonPinnedNonImported.isEmpty, "Evictable non-imported clips must be trimmed before exceeding limit")
            }
        }
    }

    @MainActor
    func testClipboardCountTrimScalesWithoutQuadraticSlowdownAt2500Items() {
        let defaults = UserDefaults(suiteName: "test.trim.scale.\(UUID().uuidString)")!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("trim-scale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, imagesDirectory: tempDir)
        let batch = (0..<2500).map { "line-\($0)-\(UUID().uuidString)" }
        _ = service.importTexts(batch)
        XCTAssertEqual(service.items.count, 2500)

        // Now enforce a tight limit = 20 and import 1 more clip — triggers trimming 2,481 items at once
        defaults.set(false, forKey: SettingsKey.noEntryLimit)
        defaults.set(20, forKey: SettingsKey.historyLimit)
        let elapsed = PerfBudget.measureThreadCPUMs {
            service.addItem(ClipboardItem(type: .code, text: "trigger-trim"))
        } / 1_000

        XCTAssertEqual(service.items.count, 20)
        XCTAssertEqual(service.items.first?.text, "trigger-trim")
        print(String(format: "CLIPBOARD_TRIM_2500_CPU_MS %.2f", elapsed * 1_000))
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(8) / 1_000, "Trimming 2,481 clips took \(elapsed)s CPU; expected fast O(N log N)")
    }

    // MARK: - 7. CalendarEntry display stripping & FilePreviewWindow PDF fullscreen invariants

    func testCalendarHomeworkTitleAndFilePreviewPDFWindowInvariants() throws {
        let entry = CalendarEntry(
            id: "c1", title: "Essay draft (11R/Geog-A/S) [Geography]",
            start: Date(), end: Date(), isAllDay: false,
            calendarName: "Canvas", colorHex: nil, location: nil, category: "canvas-homework"
        )
        XCTAssertEqual(entry.homeworkParts.title, "Essay draft (11R/Geog-A/S)")
        XCTAssertEqual(entry.homeworkDisplayTitle, "Essay draft")
        XCTAssertEqual(entry.scheduleCategory, .homework)

        // FilePreviewWindow fullscreen & safety invariants
        let style = FilePreviewWindow.preferredWindowStyle()
        XCTAssertTrue(style.contains(.titled))
        XCTAssertTrue(style.contains(.closable))
        XCTAssertTrue(style.contains(.miniaturizable))
        XCTAssertTrue(style.contains(.resizable))
        XCTAssertTrue(FilePreviewWindow.windowCollectionBehavior(isolated: false).contains(.fullScreenPrimary))
        XCTAssertFalse(FilePreviewWindow.windowCollectionBehavior(isolated: true).contains(.fullScreenPrimary))

        // Validating URLs rejects missing paths and non-file schemes
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).pdf")
        XCTAssertThrowsError(try FilePreviewWindow.validatedURL(missing))
        XCTAssertThrowsError(try FilePreviewWindow.validatedURL(URL(string: "https://example.com/doc.pdf")!))

        // Creating a real readable temp PDF validates cleanly
        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent("preview-check-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        let doc = PDFDocument()
        doc.insert(PDFPage(), at: 0)
        XCTAssertTrue(doc.write(to: pdfURL))
        XCTAssertEqual(try FilePreviewWindow.validatedURL(pdfURL), pdfURL)
    }

    // MARK: - 8. ClipImporters RFC 4180 CSV roundtrip, Clipboard search & Calculator algebra

    func testClipImportersCSVRoundTripAndSearchPerformance() {
        var rng = SplitMix64(seed: 0xC51F_4180)
        var expected: [String] = []
        var rows = ["clipboardText,other"]
        for i in 0..<60 {
            let needsSpecial = rng.bool()
            let raw = needsSpecial
                ? "row-\(i) \"quoted\", line1\nline2 \(rng.next() % 1000)"
                : "plain-\(i)-\(rng.next() % 1000)"
            expected.append(raw)
            let escaped = "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            rows.append("\(escaped),meta-\(i)")
        }
        // Prefix UTF-8 BOM + CRLF line endings + blank lines (historical BOM bug regression)
        let csvString = "\u{FEFF}" + rows.joined(separator: "\r\n\r\n")
        let parsed = ClipImporters.parseRaycastExport(Data(csvString.utf8))
        XCTAssertEqual(parsed, expected)

        // Diacritic/case-insensitive search parity and speed across 2,000 strings
        XCTAssertTrue(ClipboardService.searchText("Résumé — Draft", contains: "resume"))
        XCTAssertFalse(ClipboardService.searchText("Alpha Beta", contains: "gamma"))
        let corpus = (0..<2000).map { "Clipboard item #\($0) with some sample code" }
        var hits = 0
        let elapsed = PerfBudget.measureThreadCPUMs {
            for line in corpus where ClipboardService.searchText(line, contains: "SAMPLE") { hits += 1 }
        } / 1_000
        XCTAssertEqual(hits, 2000)
        print(String(format: "CLIPBOARD_SEARCH_2000_CPU_MS %.2f", elapsed * 1_000))
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(3) / 1_000)
    }

    func testCalculatorAlgebraicLawsOverRandomIntegers() {
        var rng = SplitMix64(seed: 0xA16E_B4A0)
        for _ in 0..<150 {
            let a = rng.int(in: -50...50)
            let b = rng.int(in: 1...50) // positive denominator / clean powers
            let lhs = try? CalculatorEvaluator.evaluate("(\(a)) + (\(b))")
            let rhs = try? CalculatorEvaluator.evaluate("(\(b)) + (\(a))")
            XCTAssertNotNil(lhs)
            XCTAssertEqual(lhs ?? .nan, rhs ?? .infinity, accuracy: 1e-9, "Addition commutativity")

            let ml = try? CalculatorEvaluator.evaluate("(\(a)) * (\(b))")
            let mr = try? CalculatorEvaluator.evaluate("(\(b)) * (\(a))")
            XCTAssertEqual(ml ?? .nan, mr ?? .infinity, accuracy: 1e-9, "Multiplication commutativity")

            let pow1 = try? CalculatorEvaluator.evaluate("(\(b)) ^ 1")
            XCTAssertEqual(pow1 ?? .nan, Double(b), accuracy: 1e-9, "x^1 == x")
            let pow0 = try? CalculatorEvaluator.evaluate("(\(b)) ^ 0")
            XCTAssertEqual(pow0 ?? .nan, 1.0, accuracy: 1e-9, "x^0 == 1")
        }
    }
}

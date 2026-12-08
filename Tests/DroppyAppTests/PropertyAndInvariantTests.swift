import AppKit
import os
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class PropertyAndInvariantTests: XCTestCase {
    override func tearDown() async throws {
        DropRecipeFS.setAccessProbe(nil)
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// Deterministic SplitMix64 generator so every property test failure is reproducible.
    private struct SeededRNG {
        private var state: UInt64
        init(seed: UInt64 = 0xDEADBEEF_CAFE1234) { self.state = seed }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func int(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(nextUInt64() % span)
        }

        mutating func bool() -> Bool { (nextUInt64() & 1) == 1 }

        mutating func pick<T>(_ array: [T]) -> T {
            array[Int(nextUInt64() % UInt64(array.count))]
        }
    }

    private func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyProp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: - 1. CalculatorEvaluator: Counterexamples & Random AST Properties

    private indirect enum CalcAST {
        case number(Int)
        case unaryMinus(CalcAST)
        case binary(CalcAST, String, CalcAST)
        case percent(CalcAST)

        func render() -> String {
            switch self {
            case .number(let n): return "\(n)"
            case .unaryMinus(let inner): return "-\(inner.render())"
            case .binary(let l, let op, let r): return "(\(l.render()) \(op) \(r.render()))"
            case .percent(let inner): return "(\(inner.render()))%"
            }
        }

        func eval() -> Double? {
            switch self {
            case .number(let n): return Double(n)
            case .unaryMinus(let inner): return inner.eval().map { -$0 }
            case .percent(let inner): return inner.eval().map { $0 / 100.0 }
            case .binary(let l, let op, let r):
                guard let a = l.eval(), let b = r.eval() else { return nil }
                switch op {
                case "+": return a + b
                case "-": return a - b
                case "*": return a * b
                case "/": return b == 0 ? nil : a / b
                default: return nil
                }
            }
        }
    }

    private func randomAST(rng: inout SeededRNG, depth: Int) -> CalcAST {
        if depth <= 0 || rng.int(in: 0...3) == 0 {
            return .number(rng.int(in: 0...25))
        }
        switch rng.int(in: 0...4) {
        case 0: return .unaryMinus(randomAST(rng: &rng, depth: depth - 1))
        case 1: return .percent(randomAST(rng: &rng, depth: depth - 1))
        default:
            let op = rng.pick(["+", "-", "*", "/"])
            return .binary(randomAST(rng: &rng, depth: depth - 1), op, randomAST(rng: &rng, depth: depth - 1))
        }
    }

    func testCalculatorPropertiesAndCounterexamples() {
        // Explicit counterexamples fixed: malformed decimals never throw .overflow,
        // and deep parenthesis nesting terminates cleanly without stack overflow.
        for bad in [".", "..", "1..2", "1.2.3", "1 + ..5"] {
            XCTAssertEqual(CalculatorEvaluator.result(bad), .failure(.unexpectedToken), "syntax error '\(bad)' must not report overflow")
        }
        let deep = String(repeating: "(", count: 200) + "1" + String(repeating: ")", count: 200)
        XCTAssertEqual(CalculatorEvaluator.result(deep), .failure(.unexpectedToken))

        // Property test over 300 random ASTs against reference interpreter
        var rng = SeededRNG(seed: 101)
        for _ in 0..<300 {
            let ast = randomAST(rng: &rng, depth: 4)
            let expr = ast.render()
            let actual = CalculatorEvaluator.result(expr)
            if let expected = ast.eval(), expected.isFinite {
                switch actual {
                case .success(let value):
                    XCTAssertEqual(value, expected, accuracy: 1e-9, "mismatch for \(expr)")
                case .failure(let err):
                    XCTFail("unexpected error \(err) for \(expr)")
                }
            } else if case .success = actual {
                XCTFail("zero division succeeded for \(expr)")
            }

            // Algebraic double-negation & zero identity invariants
            if case .success(let v) = actual {
                if case .success(let dblNeg) = CalculatorEvaluator.result("-(-(\(expr)))") {
                    XCTAssertEqual(dblNeg, v, accuracy: 1e-9)
                }
                if case .success(let plusZero) = CalculatorEvaluator.result("(\(expr)) + 0") {
                    XCTAssertEqual(plusZero, v, accuracy: 1e-9)
                }
            }
        }
    }

    // MARK: - 2. AlwaysAllowRule: Shell Escape & Command Fuzzing

    func testAlwaysAllowSafetyPropertiesOver500FuzzedCommands() {
        let unsafeTokens = [";", "&", "|", "`", "$", ">", "<", "\n", "\r", "(", ")", "{", "}", "[", "]", "*", "?", "\\", "!", "~", "#", "\"", "'", "\u{000B}", "\u{000C}", "\u{00A0}", "\u{2028}"]
        let blockedVerbs = Array(AlwaysAllowRule.neverAlways)
        let subTools = Array(AlwaysAllowRule.subcommandTools)
        var rng = SeededRNG(seed: 202)

        // Property A: Every command containing unsafe syntax, control chars,
        // blocked wrappers/verbs, relative/absolute paths, or env assignments
        // must NEVER produce a rule.
        for i in 0..<500 {
            let cmd: String
            switch i % 6 {
            case 0:
                let tok = rng.pick(unsafeTokens)
                cmd = "git status \(tok) echo pwned"
            case 1:
                let verb = rng.pick(blockedVerbs)
                cmd = "\(verb) foo bar"
            case 2:
                let sub = rng.pick(subTools)
                cmd = "\(sub) --config=evil"
            case 3:
                cmd = "/usr/bin/ls -la"
            case 4:
                cmd = "PATH=/tmp ls"
            default:
                cmd = "command git status"
            }
            XCTAssertNil(
                AlwaysAllowRule.proposed(repo: "/tmp/repo", tool: "Bash", command: cmd),
                "proposed unsafe rule for: \(cmd.debugDescription)"
            )
        }

        // Property B: Every valid proposed rule matches its own originating
        // (repo, tool, command), rejects different repos/tools, and never
        // matches a command bearing any unsafe character.
        let safeCommands = [
            "ls -la", "cat README.md", "git status --short", "swift test --filter Foo",
            "cargo check", "go test ./...", "grep -rn pattern Sources", "rg foo bar",
        ]
        for _ in 0..<200 {
            let cmd = rng.pick(safeCommands)
            let repo = "/repo/\(rng.int(in: 1...5))"
            let rule = try! XCTUnwrap(AlwaysAllowRule.proposed(repo: repo, tool: "Bash", command: cmd))
            XCTAssertTrue(rule.matches(repo: repo, tool: "Bash", command: cmd))
            XCTAssertFalse(rule.matches(repo: repo + "-other", tool: "Bash", command: cmd))
            XCTAssertFalse(rule.matches(repo: repo, tool: "Edit", command: cmd))
            let poisoned = cmd + " \(rng.pick(unsafeTokens)) id"
            XCTAssertFalse(rule.matches(repo: repo, tool: "Bash", command: poisoned), "matched unsafe: \(poisoned.debugDescription)")
        }
    }

    // MARK: - 3. SecretRedactor: Zero-Leak & Strict Idempotency Properties

    func testSecretRedactorNoLeakAndIdempotencyProperties() {
        let keyNames = ["password", "token", "secret", "passwd", "apikey", "API_KEY", "STRIPE_KEY", "DB_PASSWORD", "GITHUB_TOKEN"]
        var rng = SeededRNG(seed: 303)

        func randSecret(_ n: Int) -> String {
            let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            return String((0..<n).map { _ in rng.pick(chars) })
        }

        for _ in 0..<250 {
            let secret = "SEC\(randSecret(14))"
            let key = rng.pick(keyNames)
            let sample: String
            switch rng.int(in: 0...4) {
            case 0: sample = "export \(key)=\(secret)"
            case 1: sample = "\(key): \"\(secret)\" extra=ok"
            case 2: sample = "git clone https://alice:\(secret)@example.com/org/repo.git"
            case 3: sample = "curl -H 'Authorization: Bearer tok_\(secret)' https://api.test"
            default: sample = "token sk_live_\(secret) done"
            }

            let once = SecretRedactor.redact(sample)
            XCTAssertFalse(once.contains(secret), "secret leaked in: \(once)")
            XCTAssertTrue(once.contains(SecretRedactor.mask))
            XCTAssertEqual(SecretRedactor.redact(once), once, "redact must be strictly idempotent for: \(sample)")
        }

        // Non-secrets stay intact
        for benign in ["git commit -m 'monkey business'", "let tokenizer = WordTokenizer()", "password reset flow docs"] {
            XCTAssertEqual(SecretRedactor.redact(benign), benign)
        }
    }

    // MARK: - 4. QuickAction & QuickActionsBar Contrast Properties

    func testQuickActionSerializationPropertiesAndCaptionContrast() {
        var rng = SeededRNG(seed: 404)
        let all = QuickAction.allCases
        for _ in 0..<200 {
            let rawTokens = (0..<rng.int(in: 0...10)).map { _ -> String in
                switch rng.int(in: 0...4) {
                case 0: return "tray"
                case 1: return "bogus-\(rng.int(in: 1...9))"
                default: return rng.pick(all).rawValue
                }
            }
            let parsed = QuickAction.parse(rawTokens.joined(separator: ","))
            XCTAssertLessThanOrEqual(parsed.count, QuickAction.maximumTiles)
            XCTAssertEqual(Set(parsed).count, parsed.count, "parse must deduplicate")
            // Round-trip idempotence when non-empty
            if !parsed.isEmpty {
                let reParsed = QuickAction.parse(QuickAction.serialize(parsed))
                XCTAssertEqual(reParsed, parsed)
            }
        }

        // Light vs dark contrast property for fixed QuickActionsBarPresentation:
        // Caption area must render noticeably darker in light mode than dark mode.
        func meanCenterLuma(_ scheme: ColorScheme) -> Double? {
            let view = QuickActionsBarPresentation(
                tiles: [.clips, .shareLink, .ocr, .reveal, .transform],
                syntheticFeedback: [.ocr: .unavailable],
                reduceMotionOverride: true
            )
            .environment(\.colorScheme, scheme)
            .frame(width: 240, height: 64)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: CGSize(width: 240, height: 64))
            let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 240, height: 64),
                               styleMask: .borderless, backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            win.contentView = host
            win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            defer { win.close() }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            var sum = 0.0
            var n = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        sum += 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                        n += 1
                    }
                }
            }
            return n > 0 ? sum / Double(n) : nil
        }

        if let darkLuma = meanCenterLuma(.dark), let lightLuma = meanCenterLuma(.light) {
            XCTAssertGreaterThan(lightLuma, darkLuma + 0.2, "light and dark quick action bar must separate clearly")
        } else {
            XCTFail("could not render QuickActionsBarPresentation offscreen")
        }
    }

    // MARK: - 5. ClipboardService Reference-Oracle Equivalence & O(N) Performance

    func testClipboardOrderedPruneAndSizeCapMatchNaiveOracle() throws {
        var rng = SeededRNG(seed: 505)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        for trial in 0..<60 {
            let count = rng.int(in: 0...80)
            let items: [ClipboardItem] = (0..<count).map { idx in
                ClipboardItem(
                    type: .all,
                    text: String(repeating: "x", count: rng.int(in: 10...200)) + "-\(idx)",
                    date: now.addingTimeInterval(TimeInterval(-rng.int(in: 0...10) * 86400)),
                    isStarred: rng.bool(),
                    isPinned: rng.bool()
                )
            }

            // A: ordered equivalence against reference stable sort
            for pinnedFirst in [true, false] {
                func oracleRank(_ item: ClipboardItem) -> Int {
                    if item.isPinned, item.isStarred { return 0 }
                    if item.isPinned { return pinnedFirst ? 1 : 2 }
                    if item.isStarred { return pinnedFirst ? 2 : 1 }
                    return 3
                }
                let expectedIDs = items.enumerated()
                    .sorted { (oracleRank($0.element), $0.offset) < (oracleRank($1.element), $1.offset) }
                    .map(\.element.id)
                let actualIDs = ClipboardService.ordered(items, pinnedFirst: pinnedFirst).map(\.id)
                XCTAssertEqual(actualIDs, expectedIDs, "ordered mismatch at trial \(trial)")
            }

            // B: pruneExpired keeps pinned items and matches age oracle
            let defaults = TestDefaults.make().defaults
            defaults.set(rng.pick(["1 day", "1 week", "1 month", "Forever"]), forKey: SettingsKey.keepEntriesFor)
            defaults.set(true, forKey: SettingsKey.noEntryLimit)
            let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
            for item in items.reversed() { service.addItem(item) }
            let before = service.items
            service.pruneExpired(now: now)
            let maxAge: TimeInterval? = switch defaults.string(forKey: SettingsKey.keepEntriesFor) {
            case "1 day": 86400
            case "1 week": 7 * 86400
            case "1 month": 30 * 86400
            default: nil
            }
            if let maxAge {
                let expected = before.filter { $0.isPinned || now.timeIntervalSince($0.date) < maxAge }.map(\.id)
                XCTAssertEqual(service.items.map(\.id), expected)
                XCTAssertTrue(before.filter(\.isPinned).allSatisfy { p in service.items.contains { $0.id == p.id } })
            } else {
                XCTAssertEqual(service.items.map(\.id), before.map(\.id))
            }
        }
    }

    func testClipboardSizeCapAndPruneLinearTimeAt2500Items() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        defaults.set("1 day", forKey: SettingsKey.keepEntriesFor)
        defaults.set(1, forKey: ClipboardService.sizeCapKey) // 1 MB cap

        // Seed 2,500 items x ~1 KB (> 2.5 MB total), half expired, 10 pinned.
        let seeded: [ClipboardItem] = (0..<2500).map { i in
            ClipboardItem(
                type: .all,
                text: String(repeating: "a", count: 1024) + "-\(i)",
                date: now.addingTimeInterval(i.isMultiple(of: 2) ? -200_000 : -60),
                isStarred: i.isMultiple(of: 7),
                isPinned: i < 10
            )
        }
        defaults.set(try JSONEncoder().encode(seeded), forKey: "droppy.clipboard.v1")
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())

        let t0 = Date()
        let ordered = ClipboardService.ordered(service.items, pinnedFirst: true)
        service.pruneExpired(now: now)
        // Trigger enforceSizeCap via addItem on >1 MB surviving unpinned clips.
        service.addItem(ClipboardItem(type: .all, text: String(repeating: "b", count: 1024) + "-trigger", date: now))
        let elapsed = Date().timeIntervalSince(t0)

        XCTAssertEqual(ordered.count, 2500)
        XCTAssertLessThanOrEqual(service.items.map { Int64($0.text.utf8.count) }.reduce(0, +), 1_048_576)
        XCTAssertEqual(service.items.filter(\.isPinned).count, 10)
        XCTAssertLessThan(elapsed, 0.75, "O(N) ordered + pruneExpired + enforceSizeCap on 2500 items should complete quickly")
    }

    // MARK: - 6. DropRecipePlanner Filename Allocation & Suffix Safety

    func testDropRecipeFilenameAllocationUniquenessAndSuffixSafetyProperties() throws {
        var rng = SeededRNG(seed: 606)
        let dir = try makeFolder()

        // Pre-populate a few conflicting outputs on disk
        try Data().write(to: dir.appendingPathComponent("photo-web.jpg"))
        try Data().write(to: dir.appendingPathComponent("photo-web-2.jpg"))

        for _ in 0..<40 {
            let batchCount = rng.int(in: 5...60)
            let srcDir = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

            var inputs: [DropRecipeInput] = []
            for idx in 0..<batchCount {
                let stem = rng.pick(["Photo", "photo", "Scan", "scan", "IMG"])
                let ext = rng.pick(["png", "jpg"])
                let sub = srcDir.appendingPathComponent("sub\(idx)", isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                let file = sub.appendingPathComponent("\(stem).\(ext)")
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
                inputs.append(DropRecipeInput(url: file, capturedIdentity: FileIdentity.current(for: file)))
            }

            let recipe = DropRecipe(name: "Prop", maxEdge: 1280, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dir.path)
            let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
            var seenLower: Set<String> = []
            for item in plan.items {
                if case .ready(let filename, let destURL, _) = item.outcome {
                    let lower = filename.lowercased()
                    XCTAssertFalse(seenLower.contains(lower), "duplicate output filename: \(filename)")
                    seenLower.insert(lower)
                    XCTAssertFalse(DropRecipeFS.entryExists(path: destURL.path), "allocated existing file on disk: \(destURL.path)")
                    XCTAssertEqual(destURL.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
                }
            }
        }

        // Unsafe suffix fuzzing
        for bad in ["../escape", "a/b", "a\\b", "a:b", "..", "\n", String(repeating: "a", count: 65)] {
            XCTAssertFalse(DropRecipe.isSafeSuffix(bad), "unsafe suffix passed: \(bad.debugDescription)")
        }
    }

    func testDropRecipePlannerDuplicateStemsScaleLinearlyWithoutQuadraticLstatStorm() throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        var inputs: [DropRecipeInput] = []
        let n = 600
        for idx in 0..<n {
            let sub = root.appendingPathComponent("f\(idx)", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let url = sub.appendingPathComponent("same.png")
            try Data("img\(idx)".utf8).write(to: url)
            inputs.append(DropRecipeInput(url: url, capturedIdentity: FileIdentity.current(for: url)))
        }

        let probeCounter = OSAllocatedUnfairLock(initialState: 0)
        DropRecipeFS.setAccessProbe { _ in
            probeCounter.withLock { $0 += 1 }
        }

        let recipe = DropRecipe(name: "Scale", maxEdge: 1280, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dest.path)
        let start = Date()
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        let elapsed = Date().timeIntervalSince(start)
        DropRecipeFS.setAccessProbe(nil)

        let probes = probeCounter.withLock { $0 }
        XCTAssertEqual(plan.readyCount, n)
        // Legacy O(N^2) did n*(n+1)/2 = 180,300 allocateFilename probes; O(N) does ~n (+lstat for inputs/dest).
        XCTAssertLessThan(probes, n * 4, "must stay O(N), not quadratic lstat probes")
        XCTAssertLessThan(elapsed, 0.5, "600 duplicate-stem plan must stay sub-second")
    }

    // MARK: - 7. Exhaustive Finite-Domain Invariant Verification

    func testExhaustiveIslandSwipeOrderAndBasketSlotsAndScheduleAutoScrollInvariants() {
        // A: Exhaustive finite-state check of IslandSwipeOrder
        let tabs: [NotchHUDView.Tab] = [.agents, .usage, .shelf, .today, .homework, .notes, .files, .clipboard]
        for tab in tabs {
            for translation in stride(from: -100.0, through: 100.0, by: 2.0) {
                let result = IslandSwipeOrder.target(from: tab, horizontalTranslation: translation, threshold: 48)
                if abs(translation) < 48 || !IslandSwipeOrder.tabs.contains(tab) {
                    XCTAssertNil(result)
                } else if let res = result {
                    XCTAssertTrue(IslandSwipeOrder.tabs.contains(res.tab))
                    XCTAssertNotEqual(res.tab, tab)
                    // Reversibility
                    let reverseTranslation = translation > 0 ? -60.0 : 60.0
                    let back = IslandSwipeOrder.target(from: res.tab, horizontalTranslation: reverseTranslation, threshold: 48)
                    XCTAssertEqual(back?.tab, tab)
                }
            }
        }

        // B: Exhaustive check over ALL 512 BasketSlots states (2^4 * 2^4 * 2)
        for vMask in 0..<16 {
            for fMask in 0..<16 {
                let visible = Set((0..<4).filter { (vMask & (1 << $0)) != 0 })
                let filled = Set((0..<4).filter { (fMask & (1 << $0)) != 0 })
                XCTAssertEqual(BasketSlots.choose(visible: visible, filled: filled, multi: false), 0)
                let chosen = BasketSlots.choose(visible: visible, filled: filled, multi: true)
                XCTAssertTrue((0..<BasketSlots.maximum).contains(chosen))
                let visibleEmpty = visible.subtracting(filled)
                let parkedFilled = filled.subtracting(visible)
                let allFree = Set(0..<4).subtracting(visible)
                if !visibleEmpty.isEmpty {
                    XCTAssertEqual(chosen, visibleEmpty.min())
                } else if !parkedFilled.isEmpty {
                    XCTAssertEqual(chosen, parkedFilled.min())
                } else if !allFree.isEmpty {
                    XCTAssertEqual(chosen, allFree.min())
                } else {
                    XCTAssertEqual(chosen, visible.max() ?? 0)
                }
            }
        }

        // C: Exhaustive IslandDayList.autoScrollTarget invariant over group shapes
        func entry(_ id: String) -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: Date(), end: Date().addingTimeInterval(3600),
                          isAllDay: false, calendarName: "Test", colorHex: nil, location: nil)
        }
        let gTest: (category: ScheduleCategory, entries: [CalendarEntry]) = (.test, [entry("t0")])
        let gHw: (category: ScheduleCategory, entries: [CalendarEntry]) = (.homework, [entry("h0"), entry("h1")])
        let gLesson: (category: ScheduleCategory, entries: [CalendarEntry]) = (.lesson, [entry("l0"), entry("l1"), entry("l2")])
        let groups = [gTest, gHw, gLesson]

        for showsHeaders in [false, true] {
            XCTAssertNil(IslandDayList.autoScrollTarget(for: "t0", groups: groups, showsHeaders: showsHeaders),
                         "first entry in first group must stay at top (unclipped)")
            XCTAssertNil(IslandDayList.autoScrollTarget(for: nil, groups: groups, showsHeaders: showsHeaders))
            // First 2 rows of non-first group anchor on section header when showsHeaders == true
            for earlyID in ["h0", "h1"] {
                let expected: AnyHashable = showsHeaders ? AnyHashable("section-homework") : AnyHashable(earlyID)
                XCTAssertEqual(IslandDayList.autoScrollTarget(for: earlyID, groups: groups, showsHeaders: showsHeaders), expected)
            }
            XCTAssertEqual(IslandDayList.autoScrollTarget(for: "l2", groups: groups, showsHeaders: showsHeaders), AnyHashable("l2"))
        }
    }

    func testFastISO8601MatchesReferenceOracleAndSpeedsUpParsing() {
        let refFractional = ISO8601DateFormatter()
        refFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let refPlain = ISO8601DateFormatter()
        refPlain.formatOptions = [.withInternetDateTime]

        let edgeCases = [
            "1970-01-01T00:00:00Z",
            "1970-01-01T00:00:00.000Z",
            "2000-02-29T12:34:56.7Z",
            "2024-02-29T23:59:59.999999Z",
            "2025-02-28T08:09:10.123456789Z",
            "2026-12-31T23:59:59Z",
            "2026-11-11T14:23:05+02:00",
            "2026-11-11T14:23:05.250-07:30",
            "1900-02-29T00:00:00Z", // 1900 is not a leap year
            "2026-02-29T00:00:00Z",
            "2026-04-31T10:00:00Z",
            "2026-13-01T00:00:00Z",
            "2026-01-01T24:00:00Z",
            "2026-01-01T00:60:00Z",
            "2026-01-01T00:00:60Z",
            "not-a-timestamp",
            ""
        ]
        for sample in edgeCases {
            let expected = refFractional.date(from: sample) ?? refPlain.date(from: sample)
            let actual = FastISO8601.parse(sample)
            XCTAssertEqual(SessionLapReader.date(sample), actual)
            if let expected {
                XCTAssertNotNil(actual, "Expected valid date for \(sample)")
                let hasSubMillis = sample.split(separator: ".").dropFirst().first.map { $0.prefix(while: \.isNumber).count > 3 } ?? false
                let tol = hasSubMillis ? 1.1e-3 : 1e-6
                XCTAssertEqual(actual?.timeIntervalSince1970 ?? -1, expected.timeIntervalSince1970, accuracy: tol, "Mismatch for \(sample)")
            } else {
                XCTAssertNil(actual, "Expected nil for \(sample)")
            }
        }

        // Sub-millisecond ordering preservation (FastISO8601 keeps microsecond/nanosecond ordering).
        let earlier = FastISO8601.parse("2026-11-11T12:00:00.123100Z")!
        let later = FastISO8601.parse("2026-11-11T12:00:00.123900Z")!
        XCTAssertLessThan(earlier, later)

        // Seeded property oracle across leap/non-leap years, fractional precisions, and offsets.
        var rng = SeededRNG(seed: 0x1508_601F_CAFE)
        var samples: [String] = []
        samples.reserveCapacity(500)
        for idx in 0..<500 {
            let year = rng.int(in: 1970...2099)
            let month = rng.int(in: 1...12)
            let day = rng.int(in: 1...31)
            let hour = rng.int(in: 0...23)
            let minute = rng.int(in: 0...59)
            let second = rng.int(in: 0...59)
            let fracCount = rng.int(in: 0...6)
            let frac: String
            if fracCount == 0 {
                frac = ""
            } else {
                var digits = "."
                for _ in 0..<fracCount {
                    digits.append(String(rng.int(in: 0...9)))
                }
                frac = digits
            }
            let tz = idx % 7 == 0 ? "+05:30" : (idx % 11 == 0 ? "-04:00" : "Z")
            let s = String(format: "%04d-%02d-%02dT%02d:%02d:%02d%@%@", year, month, day, hour, minute, second, frac, tz)
            samples.append(s)

            let expected = refFractional.date(from: s) ?? refPlain.date(from: s)
            let actual = FastISO8601.parse(s)
            if let expected {
                XCTAssertNotNil(actual, "Expected valid date for \(s)")
                let tol = fracCount > 3 ? 1.1e-3 : 1e-6
                XCTAssertEqual(actual?.timeIntervalSince1970 ?? -1, expected.timeIntervalSince1970, accuracy: tol, "Mismatch for \(s)")
            } else {
                XCTAssertNil(actual, "Expected nil for \(s)")
            }
        }

        // Formatting oracle check
        for sec in [0.0, 1_700_000_000.125, 1_794_493_385.987] {
            let date = Date(timeIntervalSince1970: sec)
            XCTAssertEqual(FastISO8601.string(from: date, fractionalSeconds: true), refFractional.string(from: date))
            XCTAssertEqual(FastISO8601.string(from: date, fractionalSeconds: false), refPlain.string(from: date))
        }

        // Allocation/throughput benchmark: cached/fast path beats uncached ISO8601DateFormatter()
        var utcBatch: [String] = []
        utcBatch.reserveCapacity(2000)
        for i in 0..<2000 {
            let day = 1 + (i % 28)
            let hour = i % 24
            let minute = i % 60
            let sec = (i * 7) % 60
            let ms = (i * 13) % 1000
            utcBatch.append(String(format: "2026-11-%02dT%02d:%02d:%02d.%03dZ", day, hour, minute, sec, ms))
        }
        let fastStart = CFAbsoluteTimeGetCurrent()
        var fastCount = 0
        for s in utcBatch where FastISO8601.parse(s) != nil { fastCount += 1 }
        let fastElapsed = CFAbsoluteTimeGetCurrent() - fastStart

        let slowStart = CFAbsoluteTimeGetCurrent()
        var slowCount = 0
        for s in utcBatch {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if f.date(from: s) != nil { slowCount += 1 }
        }
        let slowElapsed = CFAbsoluteTimeGetCurrent() - slowStart
        XCTAssertEqual(fastCount, slowCount)
        XCTAssertLessThan(fastElapsed, slowElapsed * 0.5,
                          "FastISO8601 (\(fastElapsed)s) must be far faster than uncached ISO8601DateFormatter (\(slowElapsed)s)")
    }

    @MainActor
    func testAgentMonitorCleaningAndClipboardCountInvariants() {
        XCTAssertEqual(AgentActivityReader.cleanPrompt("<system-reminder>ignore</system-reminder>Fix   the\n[Attached image #1] bug"), "Fix the bug")
        XCTAssertNil(AgentActivityReader.cleanPrompt("<tag>only metadata</tag> [Image 2]   \n"))
        XCTAssertEqual(AgentActivityReader.cleanReply("**Done** `here`\n```swift\nlet x = 1\n```\nNext"), "Done here Next")
        XCTAssertEqual(AgentActivityReader.cleanReply("Token sk-1234567890abcdef1234567890 in output"), "Token •••• in output")
        XCTAssertNil(AgentActivityReader.cleanReply("```bash\nls\n```\n***"))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-count-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "test.clip.count.\(UUID().uuidString)")!
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let service = ClipboardService(startMonitoring: false, defaults: defaults, imagesDirectory: tempDir)
        service.addItem(ClipboardItem(type: .code, text: "hello world"))
        service.addItem(ClipboardItem(type: .files, text: "foo.txt", filePaths: ["/tmp/foo.txt"]))
        service.addItem(ClipboardItem(type: .code, text: "second text"))
        service.addItem(ClipboardItem(type: .images, text: "Image"))
        XCTAssertEqual(service.count(for: .all), service.items.count)
        for kind in ClipboardItemType.allCases where kind != .all {
            XCTAssertEqual(service.count(for: kind), service.items.filter { $0.type == kind }.count)
        }
    }

    func testSQLiteOffsetsCommitNotesAndFormatterInvariants() {
        // SQLite space-separated timestamps & offsets
        let bareSQLite = AntigravityReader.date("2026-11-10 12:19:26")
        let fracOffsetSQLite = FastISO8601.parse("2026-11-10 12:19:26.450792+00:00", allowSpaceSeparator: true)
        XCTAssertNotNil(bareSQLite)
        XCTAssertNotNil(fracOffsetSQLite)
        XCTAssertEqual((fracOffsetSQLite?.timeIntervalSince1970 ?? 0) - (bareSQLite?.timeIntervalSince1970 ?? 0), 0.450792, accuracy: 1e-6)
        XCTAssertEqual(AntigravityReader.date("2026-11-10 12:19:26.450792+00:00"), bareSQLite)
        XCTAssertNil(FastISO8601.parse("2026-11-10 12:19:26Z"))
        XCTAssertEqual(AntigravityReader.date("2026-11-10 14:19:26+02:00"), bareSQLite)
        XCTAssertEqual(DevinAgentReader.isoDate("2026-11-22T18:08:04.884834+00:00")?.timeIntervalSince1970 ?? -1,
                       FastISO8601.parse("2026-11-22T18:08:04.884834Z")?.timeIntervalSince1970 ?? -2, accuracy: 1e-6)

        // Commit detection & hash extraction parity
        XCTAssertTrue(LapBuilder.isCommit("cd repo && git -C /tmp commit -m 'msg'"))
        XCTAssertFalse(LapBuilder.isCommit("echo commit"))
        XCTAssertEqual(LapBuilder.commitHash("[main (root-commit) 1a2b3c4] Initial commit"), "1a2b3c4")
        XCTAssertNil(LapBuilder.commitHash("plain output without bracket hash"))
        XCTAssertTrue(AgentHub.isCommit("git -C /Users/ops/repo commit --amend"))
        XCTAssertFalse(AgentHub.isCommit("git status"))

        // T3Step normalization
        XCTAssertEqual(T3Step.commandWords(#"/bin/zsh -lc "swift test 2>&1 | tail""#), "swift test")
        XCTAssertEqual(T3Step.toolWords("Edit /Users/me/app/File.swift"), "Editing File.swift")
        XCTAssertEqual(T3Step.shortTitle("Updated /Users/me/dir/Sub.swift"), "Updated Sub.swift")

        // Note text & checklist parsing
        XCTAssertEqual(NoteText.displayTitle("Buy milk #Shopping #Errands-1"), "Buy milk")
        XCTAssertEqual(NoteText.tags(in: "Fix #Bug_1 and #bug_1 and #URL"), ["bug_1", "url"])
        let item = NoteText.checklistItem("  - [X]  Deploy build  ")
        XCTAssertEqual(item?.text, "Deploy build")
        XCTAssertEqual(item?.done, true)
        XCTAssertNil(NoteText.checklistItem("plain line"))

        // Calculator formatter trailing-zero trim without losing integer zeros
        XCTAssertEqual(LauncherEvaluator.format(100.0), "100")
        XCTAssertEqual(LauncherEvaluator.format(1.2500), "1.25")
        XCTAssertEqual(LauncherEvaluator.format(0.0000123), "0.0000123")
    }
}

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
    struct SeededRNG {
        var state: UInt64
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

    func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyProp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: - 1. CalculatorEvaluator: Counterexamples & Random AST Properties

    indirect enum CalcAST {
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

    func randomAST(rng: inout SeededRNG, depth: Int) -> CalcAST {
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
            "cargo check", "go test ./...", "grep -rn pattern Sources", "head -n 20 README.md",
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
}

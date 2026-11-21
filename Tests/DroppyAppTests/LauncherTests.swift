import Carbon.HIToolbox
import Darwin
import Foundation
import XCTest
@testable import DroppyApp

/// Process CPU time in milliseconds. Unlike a wall clock this keeps measuring
/// the query's own cost when a busy host deschedules the test process.
private func launcherCPUMilliseconds() -> Double {
    var stamp = timespec()
    guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &stamp) == 0 else { return 0 }
    return Double(stamp.tv_sec) * 1_000 + Double(stamp.tv_nsec) / 1_000_000
}

/// Pulse's pure core: ranking, the calculator, unit conversion, honest
/// currency offline behaviour, caps and hotkey conflict copy. Nothing in this
/// file opens a panel, presses a key or touches the live clipboard.
@MainActor
final class LauncherTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private func candidate(_ title: String, group: LauncherGroup = .apps,
                           subtitle: String? = nil, keywords: String? = nil) -> LauncherCandidate {
        LauncherCandidate(
            id: "\(title)-\(group.rawValue)-\(UUID().uuidString)",
            title: title,
            subtitle: subtitle,
            keywords: keywords,
            symbol: "app.dashed",
            group: group,
            kind: .app,
            payload: .app(path: "/Applications/\(title).app")
        )
    }

    private func evaluation(_ text: String, rate: (@Sendable (String, String) async throws -> Double)? = nil) async -> LauncherEvaluation? {
        await LauncherEvaluator.evaluate(query: text, rateProvider: rate)
    }

    // MARK: - Ranking

    func testRankingPrefersPrefixOverSubstringAndDropsNonMatches() {
        let list = [
            candidate("Notes", keywords: "text todo"),
            candidate("Notebook", keywords: "journal"),
            candidate("Safari", subtitle: "Notes icon")
        ]
        let ranked = LauncherRanking.ranked(list, query: "note")
        XCTAssertEqual(ranked.map(\.title), ["Notes", "Notebook", "Safari"])
        XCTAssertTrue(ranked[0].score > ranked[1].score)
        XCTAssertTrue(LauncherRanking.ranked(list, query: "zzzz").isEmpty)
    }

    func testRankingMatchesKeywordsAndInitials() {
        let list = [candidate("System Settings", keywords: "preferences")]
        XCTAssertFalse(LauncherRanking.ranked(list, query: "preferences").isEmpty)
        XCTAssertFalse(LauncherRanking.ranked(list, query: "ss").isEmpty)
    }

    func testQueryP95OnFixtureListIsUnder50Milliseconds() {
        var list: [LauncherCandidate] = []
        for index in 0..<400 {
            list.append(candidate("Item \(index)", subtitle: "Fixture \(index)", keywords: "sample searchable \(index)"))
        }
        let queries = ["item 3", "fixture 25", "sample 100", "zz", "item"]
        var samples: [Double] = []
        samples.reserveCapacity(60)
        // Measure CPU time, not wall time: on a busy host the test process is
        // descheduled for hundreds of milliseconds at a time, which measures
        // the host's queue depth rather than the cost of a launcher query.
        // Process CPU time still catches any algorithmic regression, and the
        // 50 ms budget is unchanged.
        for iteration in 0..<60 {
            let start = launcherCPUMilliseconds()
            _ = LauncherRanking.ranked(list, query: queries[iteration % queries.count])
            samples.append(launcherCPUMilliseconds() - start)
        }
        samples.sort()
        let p95 = samples[Int((Double(samples.count) * 0.95).rounded(.up)) - 1]
        print("Pulse query p95 (400 fixtures, 60 runs): \(String(format: "%.3f", p95)) ms")
        XCTAssertLessThan(p95, 50, "Ranking p95 should stay well under one frame's budget")
    }

    // MARK: - Caps and grouping

    func testResultCapIsEnforced() {
        let list = (0..<100).map { candidate("Match \($0)") }
        XCTAssertEqual(LauncherRanking.ranked(list, query: "match").count, LauncherLimits.maxResults)
    }

    func testGroupingAppliesPerGroupCapAndKeepsOrder() {
        let apps = (0..<12).map { candidate("App \($0)", group: .apps) }
        let settings = (0..<8).map { candidate("Settings \($0)", group: .settings, keywords: "app set") }
        let ranked = LauncherRanking.ranked(apps + settings, query: "app set", cap: LauncherLimits.rankingPool)
        let sections = LauncherSources.grouped(ranked)
        XCTAssertEqual(sections.map(\.group), [.apps, .settings])
        XCTAssertLessThanOrEqual(sections.first?.items.count ?? 0, LauncherLimits.maxResultsPerGroup)
        XCTAssertLessThanOrEqual(sections.last?.items.count ?? 0, LauncherLimits.maxResultsPerGroup)
        XCTAssertLessThanOrEqual(sections.flatMap(\.items).count, LauncherLimits.maxResults)
    }

    // MARK: - Calculator

    func testArithmeticPrecedenceParenthesesDecimalsAndModulo() {
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("2 + 3 * 4").arithmeticValue, 14.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("(2 + 3) * 4").arithmeticValue, 20.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("1.5 * 2").arithmeticValue, 3.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("7 % 3").arithmeticValue, 1.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("2(3 + 4)").arithmeticValue, 14.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("-3 + 5").arithmeticValue, 2.0)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("10 / 4").arithmeticValue, 2.5)
    }

    func testDivideByZeroAndMalformedExpressionsReportErrors() {
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("5 / 0").errorMessage, "Can’t divide by zero.")
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("5 % 0").errorMessage, "Can’t divide by zero.")
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("2 +").errorMessage, "Check the expression.")
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("(2 + 3").errorMessage, "Check the expression.")
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("1..2").errorMessage, "Check the expression.")
    }

    func testOrdinarySearchWordsAreNotEvaluated() async {
        let notes = await evaluation("notes app")
        let hello = await evaluation("hello world")
        let plus = await evaluation("c++")
        XCTAssertNil(notes)
        XCTAssertNil(hello)
        XCTAssertNil(plus)
        XCTAssertFalse(LauncherEvaluator.looksEvaluable("add two numbers"))
    }

    // MARK: - Units

    func testUnitConversions() async throws {
        let kmToMi = await evaluation("10 km to mi")
        XCTAssertEqual(try XCTUnwrap(kmToMi?.conversionValue), 6.2137, accuracy: 0.001)

        let cToF = await evaluation("100 c in f")
        XCTAssertEqual(try XCTUnwrap(cToF?.conversionValue), 212, accuracy: 0.001)

        let hours = await evaluation("2 h to s")
        XCTAssertEqual(try XCTUnwrap(hours?.conversionValue), 7_200, accuracy: 0.001)

        let kgToLb = await evaluation("1 kg to lb")
        XCTAssertEqual(try XCTUnwrap(kgToLb?.conversionValue), 2.20462, accuracy: 0.001)

        let data = await evaluation("1 mb to kib")
        XCTAssertNotNil(data?.conversionValue)
    }

    func testUnknownUnitReportsHonestly() async {
        let result = await evaluation("10 parsecs to furlongs")
        XCTAssertEqual(result?.errorMessage, "I don’t know that unit.")
    }

    // MARK: - Currency

    func testCurrencyOfflineIsLabelledAndNeverInventsANumber() async {
        struct Failure: Error {}
        let result = await evaluation("100 usd to eur", rate: { _, _ in throw Failure() })
        guard case .error(let message)? = result else {
            return XCTFail("Expected an offline error, got \(String(describing: result))")
        }
        XCTAssertEqual(message, LauncherEvaluator.currencyUnavailableMessage)
        XCTAssertTrue(message.contains("internet"))
        XCTAssertTrue(message.contains("no exchange rate shown offline"))
    }

    func testCurrencySuccessCarriesLiveRateLabel() async {
        let result = await evaluation("100 usd to eur", rate: { _, _ in 0.92 })
        guard case .currency(_, let from, let to, let resultValue)? = result else {
            return XCTFail("Expected a currency result")
        }
        XCTAssertEqual(from, "USD")
        XCTAssertEqual(to, "EUR")
        XCTAssertEqual(resultValue, 92, accuracy: 0.001)
        XCTAssertEqual(LauncherEvaluator.display(result!).detail, LauncherEvaluator.currencyLabel)
    }

    func testSmallAndNearWholeResultsKeepTheirDigits() {
        XCTAssertEqual(LauncherEvaluator.format(0.000001), "0.000001")
        XCTAssertEqual(LauncherEvaluator.format(-0.00002345678), "-0.00002346")
        XCTAssertEqual(LauncherEvaluator.format(2.00004), "2")
        XCTAssertEqual(LauncherEvaluator.format(1.5), "1.5")
        XCTAssertEqual(LauncherEvaluator.format(0.125), "0.125")
        XCTAssertEqual(LauncherEvaluator.format(42), "42")
    }

    // MARK: - Snippets and hotkey copy

    func testSnippetRoundTripThroughRawKey() {
        let domain = TestDefaults.make("PulseSnippets")
        let snippets = [LauncherSnippet(title: "Address", text: "12 Example Street")]
        LauncherSnippets.save(snippets, to: domain.defaults)
        XCTAssertEqual(LauncherSnippets.load(from: domain.defaults), snippets)
        XCTAssertNotNil(domain.defaults.data(forKey: LauncherSnippets.key))
    }

    func testLauncherNeverAutoEnablesAndReadsItsOwnKeys() {
        let fresh = TestDefaults.make("PulseOff")
        let center = LauncherCenter(defaults: fresh.defaults)
        XCTAssertFalse(center.isEnabled)
        XCTAssertEqual(center.hotkey, KeyCombo(keyCode: kVK_Space, modifiers: optionKey))

        let enabled = TestDefaults.make("PulseOn")
        enabled.defaults.set(true, forKey: LauncherKeys.enabled)
        enabled.defaults.set(KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey | cmdKey).stored,
                             forKey: LauncherKeys.hotkey)
        let restored = LauncherCenter(defaults: enabled.defaults)
        XCTAssertTrue(restored.isEnabled)
        XCTAssertEqual(restored.hotkey, KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey | cmdKey))
    }

    func testConflictCopyIsPlainEnglishAndNamesTheShortcut() {
        let combo = KeyCombo(keyCode: kVK_Space, modifiers: optionKey)
        let note = LauncherCenter.conflictNote(for: combo)
        XCTAssertTrue(note.contains("⌥ Space"))
        XCTAssertTrue(note.contains("another app or macOS"))
        XCTAssertTrue(note.contains("won’t take over"))
        XCTAssertEqual(LauncherCenter.defaultConflictNote, note)
    }
}

// MARK: - Test conveniences

private extension LauncherEvaluation {
    var arithmeticValue: Double? {
        if case .arithmetic(let value) = self { return value }
        return nil
    }

    var conversionValue: Double? {
        if case .conversion(_, _, _, let value) = self { return value }
        return nil
    }

    var errorMessage: String? {
        if case .error(let message) = self { return message }
        return nil
    }
}

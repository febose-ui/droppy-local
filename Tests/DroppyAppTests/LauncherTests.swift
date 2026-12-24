import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import XCTest
@testable import DroppyApp

/// Process CPU time in milliseconds. Unlike a wall clock this keeps measuring
/// the query's own cost when a busy host deschedules the test process.
private func launcherCPUMilliseconds() -> Double {
    PerfBudget.processCPUMilliseconds()
}

private func launcherFootprintMiB() -> Double {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rebound)
        }
    }
    guard result == 0 else { return 0 }
    return Double(info.ri_phys_footprint) / 1_048_576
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

    /// Five-thousand-record keystroke drill: candidates are the indexed form
    /// the launcher should reuse, then each progressive keystroke is scored
    /// with process CPU time. Printing per-query medians keeps host load
    /// visible in the log while the assertion guards the one-frame budget.
    func testFiveThousandIndexKeystrokeMediansStayUnderOneFrame() {
        var records: [LauncherAppRecord] = []
        records.reserveCapacity(5_000)
        for index in 0..<5_000 {
            let name = "Searchable Fixture \(index) \(index % 17)"
            records.append(LauncherAppRecord(
                name: name,
                path: "/Applications/Fixture\(index).app",
                bundleID: "local.droppy.fixture\(index)"
            ))
        }

        let indexed = LauncherSources.appCandidates(records)
        let footprintBefore = launcherFootprintMiB()
        let keystrokes = ["s", "se", "sea", "searc", "search", "zzzzzz"]
        var medians: [String: Double] = [:]
        var metricsByQuery: [String: LauncherRanking.Metrics] = [:]
        for query in keystrokes {
            var samples: [Double] = []
            samples.reserveCapacity(15)
            for _ in 0..<15 {
                let start = launcherCPUMilliseconds()
                let result = LauncherRanking.rankedWithMetrics(indexed, query: query, cap: LauncherLimits.rankingPool)
                samples.append(launcherCPUMilliseconds() - start)
                XCTAssertLessThanOrEqual(result.items.count, LauncherLimits.rankingPool)
                metricsByQuery[query] = result.metrics
            }
            samples.sort()
            medians[query] = samples[samples.count / 2]
        }
        for query in keystrokes {
            print("Pulse 5000-query \(query) median CPU: \(String(format: "%.3f", medians[query] ?? -1)) ms")
        }
        print("Pulse 5000-query retained footprint delta: \(String(format: "%.3f", launcherFootprintMiB() - footprintBefore)) MiB")
        for query in keystrokes {
            guard let metrics = metricsByQuery[query] else {
                XCTFail("missing ranking metrics for \(query)")
                continue
            }
            XCTAssertEqual(metrics.scoredCandidates, 5_000,
                           "each keystroke must score the indexed 5,000-candidate projection exactly once")
            XCTAssertLessThanOrEqual(metrics.heapAppends + metrics.heapReplacements,
                                     max(LauncherLimits.rankingPool, metrics.positiveScores),
                       "top-k selection must do no more heap insertions than positive candidates")
        }
    }

    // MARK: - Caps and grouping

    func testRankedPoolMatchesIndependentFullySortedOrder() {
        var source: [LauncherCandidate] = []
        source.reserveCapacity(153)
        for index in 0..<150 {
            let group = LauncherGroup.allCases[index % LauncherGroup.allCases.count]
            let title: String
            let subtitle: String?
            let keywords: String?
            switch index % 4 {
            case 0:
                title = "Match \(index)"
                subtitle = nil
                keywords = nil
            case 1:
                title = "A Match \(index)"
                subtitle = "launcher fixture"
                keywords = nil
            case 2:
                title = "Unmatched \(index)"
                subtitle = nil
                keywords = "launcher"
            default:
                title = "Other \(index)"
                subtitle = nil
                keywords = "match launcher"
            }
            source.append(LauncherCandidate(
                id: "oracle-\(index)",
                title: title,
                subtitle: subtitle,
                keywords: keywords,
                symbol: "app.dashed",
                group: group,
                kind: .app,
                payload: .app(path: "/Applications/Oracle\(index).app")
            ))
        }
        // Equal normalized titles must fall back to the stable group/id key;
        // reverse their insertion order so selection cannot accidentally depend
        // on input order.
        for group in [LauncherGroup.windows, .apps, .settings] {
            source.append(LauncherCandidate(
                id: "shared-\(group.rawValue)",
                title: "Match Twin",
                subtitle: nil,
                keywords: nil,
                symbol: "app.dashed",
                group: group,
                kind: .app,
                payload: .app(path: "/Applications/Shared\(group.rawValue).app")
            ))
        }
        // A fixed coprime permutation decorrelates input order from score,
        // title and id without making the test random.
        let count = source.count
        let list = source.indices.map { source[($0 * 73) % count] }
        let folded = LauncherRanking.NormalizedQuery("match")
        let expected = source.compactMap { item -> (candidate: LauncherCandidate, score: Int)? in
            let value = LauncherRanking.score(query: folded, candidate: item)
            return value > 0 ? (item, value) : nil
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.candidate.normalizedTitle != rhs.candidate.normalizedTitle {
                return lhs.candidate.normalizedTitle < rhs.candidate.normalizedTitle
            }
            let leftID = "\(lhs.candidate.group.rawValue).\(lhs.candidate.id)"
            let rightID = "\(rhs.candidate.group.rawValue).\(rhs.candidate.id)"
            return leftID < rightID
        }.prefix(LauncherLimits.rankingPool).map {
            "\($0.candidate.group.rawValue).\($0.candidate.id)"
        }

        let ranked = LauncherRanking.ranked(list, query: "match", cap: LauncherLimits.rankingPool)
        XCTAssertEqual(ranked.map(\.id), Array(expected))
    }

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

    func testSmallAndNearWholeResultsKeepTheirDigits() {
        // PR 37: the old formatter rounded sub-1 values to "0" and left
        // "2.0000" on near-whole results.
        XCTAssertEqual(LauncherEvaluator.format(0.000001), "0.000001")
        XCTAssertEqual(LauncherEvaluator.format(-0.00002345678), "-0.00002346")
        XCTAssertEqual(LauncherEvaluator.format(2.00004), "2")
        XCTAssertEqual(LauncherEvaluator.format(1.5), "1.5")
        XCTAssertEqual(LauncherEvaluator.format(0.125), "0.125")
        XCTAssertEqual(LauncherEvaluator.format(42), "42")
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
        XCTAssertEqual(center.hotkey, LauncherCenter.defaultHotkey)

        let enabled = TestDefaults.make("PulseOn")
        enabled.defaults.set(true, forKey: LauncherKeys.enabled)
        enabled.defaults.set(KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey | cmdKey).stored,
                             forKey: LauncherKeys.hotkey)
        let restored = LauncherCenter(defaults: enabled.defaults)
        XCTAssertTrue(restored.isEnabled)
        XCTAssertEqual(restored.hotkey, KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey | cmdKey))
    }

    func testConflictCopyIsPlainEnglishAndNamesTheShortcut() {
        // A combo with no known rival gets the generic owner-keeps-it note.
        let combo = KeyCombo(keyCode: kVK_ANSI_P, modifiers: cmdKey | optionKey | controlKey | shiftKey)
        let note = LauncherCenter.conflictNote(for: combo)
        XCTAssertTrue(note.contains("⌃ ⌥ ⇧ ⌘ P"))
        XCTAssertTrue(note.contains("another app or macOS"))
        XCTAssertTrue(note.contains("stays with its owner"))
        // The default is ⇧⌥ Space — free of rivals, so its note is generic.
        XCTAssertEqual(LauncherCenter.defaultConflictNote,
                       LauncherCenter.conflictNote(for: LauncherCenter.defaultHotkey))
    }

    // MARK: - Default hotkey and migration

    func testDefaultHotkeyIsShiftOptionSpace() {
        // ⇧⌥ Space: the old bare ⌥ Space default ate the system
        // non-breaking-space text entry in every app.
        XCTAssertEqual(LauncherCenter.defaultHotkey,
                       KeyCombo(keyCode: kVK_Space, modifiers: shiftKey | optionKey))
        XCTAssertEqual(LauncherCenter.legacyDefaultHotkey,
                       KeyCombo(keyCode: kVK_Space, modifiers: optionKey))
        let center = LauncherCenter(defaults: TestDefaults.make("PulseFreshDefault").defaults)
        XCTAssertEqual(center.hotkey, .init(keyCode: kVK_Space, modifiers: shiftKey | optionKey))
    }

    func testStoredOldDefaultMigratesToShiftOptionSpace() {
        let domain = TestDefaults.make("PulseMigrate")
        domain.defaults.set(LauncherCenter.legacyDefaultHotkey.stored, forKey: LauncherKeys.hotkey)
        let center = LauncherCenter(defaults: domain.defaults)
        XCTAssertEqual(center.hotkey, LauncherCenter.defaultHotkey)
        // The upgrade is persisted, so the next launch does not re-migrate.
        XCTAssertEqual(domain.defaults.string(forKey: LauncherKeys.hotkey),
                       LauncherCenter.defaultHotkey.stored)
    }

    func testUserChosenHotkeySurvivesMigration() {
        let domain = TestDefaults.make("PulseCustomKey")
        let custom = KeyCombo(keyCode: kVK_ANSI_P, modifiers: optionKey | cmdKey)
        domain.defaults.set(custom.stored, forKey: LauncherKeys.hotkey)
        let center = LauncherCenter(defaults: domain.defaults)
        XCTAssertEqual(center.hotkey, custom)
        XCTAssertEqual(domain.defaults.string(forKey: LauncherKeys.hotkey), custom.stored)
    }

    func testNewDefaultRegistersAdvisoryFreeWhileOldOneIsFlagged() {
        // The whole point of the move: the new default collides with nothing
        // the advisor knows about.
        XCTAssertTrue(LauncherCenter.advisories(for: LauncherCenter.defaultHotkey).isEmpty)
        XCTAssertFalse(LauncherCenter.advisories(for: LauncherCenter.legacyDefaultHotkey).isEmpty)
    }

    // MARK: - Real registration through Carbon

    func testEnabledCenterRegistersAndReportsTheRealHotkey() {
        let exotic = KeyCombo(keyCode: kVK_F18, modifiers: cmdKey | optionKey | shiftKey | controlKey)
        let center = LauncherCenter(defaults: TestDefaults.make("PulseReg").defaults)
        center.setHotkey(exotic)
        center.setEnabled(true)
        defer { center.stop() }
        XCTAssertEqual(center.hotkeyRegistration, .registered)
        XCTAssertNil(center.registrationFailure)

        center.setEnabled(false)
        XCTAssertEqual(center.hotkeyRegistration, .inactive)
        // Disabling must really unregister: another center takes the combo
        // immediately if the key was handed back (the earlier implementation
        // left it registered until the next successful registration).
        let probe = HotKeyCenter()
        defer { probe.unregisterAll() }
        XCTAssertEqual(
            probe.registerDetailed(keyCode: exotic.keyCode, modifiers: exotic.modifiers) {},
            .registered,
            "the combo must be free again once Pulse is switched off"
        )
    }

    func testSuspendAndResumeFlipRegistrationState() {
        let center = LauncherCenter(defaults: TestDefaults.make("PulseSuspend").defaults)
        center.setHotkey(KeyCombo(keyCode: kVK_F17, modifiers: cmdKey | optionKey | shiftKey | controlKey))
        center.setEnabled(true)
        defer { center.stop() }
        center.suspendHotkey()
        XCTAssertEqual(center.hotkeyRegistration, .inactive)
        center.resumeHotkey()
        XCTAssertEqual(center.hotkeyRegistration, .registered)
    }

    // MARK: - Real source providers

    /// A regular-activation process is not automatically a user app: the test
    /// host itself is one with an `.xctest` bundle. Only real named `.app`
    /// bundles become launcher rows.
    func testRunningAppRecordsKeepOnlyNamedAppBundles() {
        let app = LauncherSources.runningAppRecord(name: "Safari", bundlePath: "/Applications/Safari.app", bundleID: "com.apple.Safari")
        XCTAssertEqual(app?.name, "Safari")
        XCTAssertEqual(app?.path, "/Applications/Safari.app")

        let unnamed = LauncherSources.runningAppRecord(name: nil, bundlePath: "/Applications/Thing.app", bundleID: nil)
        XCTAssertEqual(unnamed?.name, "Thing", "a nameless app falls back to its file name")
        let blank = LauncherSources.runningAppRecord(name: "", bundlePath: "/Applications/Thing.app", bundleID: nil)
        XCTAssertEqual(blank?.name, "Thing")

        XCTAssertNil(LauncherSources.runningAppRecord(name: "Tests", bundlePath: "/tmp/Build/Tests.xctest", bundleID: nil),
                     "a test host registered as regular is not a launchable app")
        XCTAssertNil(LauncherSources.runningAppRecord(name: "Helper", bundlePath: "/tmp/Build/Helper.appex", bundleID: nil))
    }

    func testDiscoverAppsReturnsRealApplications() {
        let apps = LauncherSources.discoverApps()
        XCTAssertFalse(apps.isEmpty, "a Mac with /Applications must discover apps")
        XCTAssertEqual(apps.count, Set(apps.map(\.path)).count, "records dedupe by path")
        let malformed = apps.filter { $0.name.isEmpty || !$0.path.hasSuffix(".app") }
        XCTAssertTrue(malformed.isEmpty, "records must be named app bundles: \(malformed.map { "\($0.name)|\($0.path)" })")
        let target = apps[0]
        let hits = LauncherRanking.ranked(LauncherSources.appCandidates(apps), query: target.name)
        XCTAssertTrue(hits.contains { $0.payload == .app(path: target.path) })
    }

    func testRefreshingAppsDoesNotWaitForColdDiscovery() {
        let center = LauncherCenter(
            defaults: TestDefaults.make("PulseAsyncApps").defaults,
            appRecordsLoader: {
                usleep(500_000)
                return []
            }
        )
        let refreshCPUMs = PerfBudget.measureThreadCPUMs {
            center.refreshApps()
        }
        print(String(format: "LAUNCHER_REFRESH_APPS_CPU_MS %.3f", refreshCPUMs))
        XCTAssertLessThan(refreshCPUMs, PerfBudget.loadScaledMilliseconds(10),
                          "cold /Applications bundle metadata must load off the main actor")
    }

    func testSettingsCandidatesCoverEveryRealPane() {
        let candidates = LauncherSources.settingsCandidates(routes: SettingsRoute.allCases)
        XCTAssertEqual(candidates.count, SettingsRoute.allCases.count)
        for candidate in candidates {
            guard case .settingsPane(let raw) = candidate.payload else {
                XCTFail("settings candidate without a route payload")
                continue
            }
            XCTAssertNotNil(SettingsRoute(rawValue: raw), "candidate \(candidate.id) names a real route")
        }
        // The real index answers real searches. Queries go through the raw
        // English keywords so the assertions hold under any active locale.
        XCTAssertEqual(
            LauncherRanking.ranked(candidates, query: "battery").first?.payload,
            .settingsPane(route: SettingsRoute.liveActivities.rawValue)
        )
        XCTAssertEqual(
            LauncherRanking.ranked(candidates, query: "history limit").first?.payload,
            .settingsPane(route: SettingsRoute.clipboard.rawValue)
        )
    }

    func testClipProviderReadsASeededClipboardService() {
        let domain = TestDefaults.make("PulseClips")
        let service = ClipboardService(
            startMonitoring: false,
            defaults: domain.defaults,
            pasteboard: TestDefaults.pasteboard()
        )
        service.recordCapture(ClipboardItem(type: .all, text: "quartz-seeded-phrase-42"))
        let records = LauncherSources.clipRecords(service.items)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].title, "quartz-seeded-phrase-42")
        XCTAssertEqual(records[0].id, service.items[0].id.uuidString)
        let hits = LauncherRanking.ranked(LauncherSources.clipCandidates(records), query: "quartz")
        XCTAssertEqual(hits.first?.payload, .clip(id: records[0].id))
    }

    func testWindowListSeamParsesRealShapedRows() {
        let raw: [[String: Any]] = [
            [kCGWindowLayer as String: 0, kCGWindowName as String: "Release notes — Droppy",
             kCGWindowOwnerName as String: "Safari", kCGWindowNumber as String: 4321],
            [kCGWindowLayer as String: 25, kCGWindowName as String: "utility layer",
             kCGWindowOwnerName as String: "Dock", kCGWindowNumber as String: 7],
            [kCGWindowLayer as String: 0, kCGWindowName as String: "",
             kCGWindowOwnerName as String: "Empty", kCGWindowNumber as String: 9],
            [kCGWindowLayer as String: 0, kCGWindowOwnerName as String: "NoTitle",
             kCGWindowNumber as String: 10],
        ]
        let entries = WindowList.entries(from: raw)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].owner, "Safari")
        let hits = LauncherRanking.ranked(LauncherSources.windowCandidates(entries), query: "release")
        XCTAssertEqual(hits.first?.payload, .window(owner: "Safari"))
        // The live CGWindowList call must at least answer; a headless host
        // may simply have no layer-0 windows.
        _ = WindowList.onScreen()
    }

    // MARK: - Files: real index and real folders

    func testFileSearchScopedToTempDirFindsRealFiles() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PulseFiles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["quartz report alpha.txt", "quartz report beta.txt", "unrelated.md"] {
            try "fixture".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("deep", isDirectory: true), withIntermediateDirectories: true)
        try "fixture".write(to: folder.appendingPathComponent("deep/quartz report nested.txt"),
                            atomically: true, encoding: .utf8)

        // Temp folders are never Spotlight-indexed; the scoped search must
        // still return the real files through the filesystem walk.
        let search = LauncherFileSearch()
        let hits = await search.search("quartz report", scopes: [folder])
        let names = hits.map(\.name).sorted()
        XCTAssertTrue(names.contains("quartz report alpha.txt"))
        XCTAssertTrue(names.contains("quartz report beta.txt"))
        XCTAssertTrue(names.contains("quartz report nested.txt"))
        XCTAssertFalse(names.contains("unrelated.md"))
        let scopePath = LauncherFileSearch.canonicalPath(folder.path)
        XCTAssertTrue(hits.allSatisfy { $0.path.hasPrefix(scopePath) },
                      "hits must use the same canonical spelling as the merge")

        // The walk itself is case- and diacritic-insensitive like the index.
        let walked = LauncherFileSearch.scanHits(in: [folder], matching: "QUARTZ")
        XCTAssertEqual(walked.count, 3)
    }

    func testFileHitsDedupeAcrossVarAndPrivateVarSpellings() throws {
        // The index and the filesystem walk can name the same real file
        // through different aliases. Deduping the raw strings used to show it
        // twice. Symlink resolution needs the file to exist, so use a real one.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PulsePaths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("report.txt")
        try "fixture".write(to: file, atomically: true, encoding: .utf8)
        let canonical = LauncherFileSearch.canonicalPath(file.path)
        XCTAssertTrue(canonical.hasPrefix("/private/var/"), "fixture: \(canonical)")
        // /var is a symlink to /private/var, so both spellings reach the file.
        let alias = "/var" + String(canonical.dropFirst("/private/var".count))
        XCTAssertEqual(LauncherFileSearch.canonicalPath(alias), canonical)

        let merged = LauncherFileSearch.mergedHits([
            [LauncherFileHit(name: "report.txt", path: canonical)],
            [LauncherFileHit(name: "report.txt", path: alias),
             LauncherFileHit(name: "other.txt", path: folder.appendingPathComponent("other.txt").path)],
        ])
        XCTAssertEqual(merged.map(\.path), [canonical, folder.appendingPathComponent("other.txt").path])
        XCTAssertEqual(LauncherFileSearch.mergedHits(
            [[LauncherFileHit(name: "a", path: file.path),
              LauncherFileHit(name: "b", path: folder.appendingPathComponent("other.txt").path)]], limit: 1
        ).count, 1)
    }

    func testStoredLegacyHotkeyExposesItsAdvisoryToTheSettingsRow() {
        let domain = TestDefaults.make("PulseAdvisoryRow")
        let center = LauncherCenter(defaults: domain.defaults)
        center.setHotkey(LauncherCenter.legacyDefaultHotkey)
        XCTAssertFalse(center.hotkeyAdvisories.isEmpty,
                       "the Settings row must be able to show a proactive warning")
        XCTAssertTrue(center.hotkeyAdvisories[0].message.contains("non-breaking space"))
        XCTAssertTrue(LauncherCenter.advisories(for: LauncherCenter.defaultHotkey).isEmpty)
    }

    func testFileSearchAnswersTheRealIndexWithinItsTimeout() async {
        let search = LauncherFileSearch()
        let start = ContinuousClock.now
        let hits = await search.search("the")
        let elapsed = ContinuousClock.now - start
        // Bounded by the documented timeout plus scheduling slack; the index
        // answers whatever it has, never a hang.
        XCTAssertLessThan(elapsed, .seconds(2))
        XCTAssertLessThanOrEqual(hits.count, LauncherLimits.fileResults)
        XCTAssertTrue(hits.allSatisfy { $0.path.hasPrefix("/") })
    }

    // MARK: - End-to-end pipeline

    /// Awaits the first results publish after a keystroke — local sources,
    /// not the file merge — and reports the wall time it took.
    @discardableResult
    private func waitForResults(
        _ center: LauncherCenter, query: String, timeout: Duration = .seconds(3)
    ) async -> Duration {
        let before = center.resultsVersion
        let start = ContinuousClock.now
        center.setQuery(query)
        while center.resultsVersion == before, ContinuousClock.now - start < timeout {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return ContinuousClock.now - start
    }

    private func seededCenter(_ label: String, snippets: Int = 40) -> LauncherCenter {
        let domain = TestDefaults.make(label)
        LauncherSnippets.save(
            (0..<snippets).map { LauncherSnippet(title: "deploy note \($0)", text: "step \($0)") },
            to: domain.defaults
        )
        let center = LauncherCenter(defaults: domain.defaults)
        // Keep the live providers real but quiet: a named empty clip seam and
        // the genuine window list.
        center.clipItems = { [] }
        center.refreshApps()
        return center
    }

    func testEndToEndPipelineP95WithoutDwell() async {
        let center = seededCenter("PulseE2E")
        defer { center.stop() }
        center.searchDwell = 0
        let queries = ["deploy", "settings", "clip", "zzzz", "2+2"]
        var wall: [Double] = []
        var cpu: [Double] = []
        for iteration in 0..<40 {
            let cpuStart = launcherCPUMilliseconds()
            let elapsed = await waitForResults(center, query: queries[iteration % queries.count])
            cpu.append(launcherCPUMilliseconds() - cpuStart)
            wall.append(elapsed.millisecondsD)
        }
        wall.sort(); cpu.sort()
        let wallP95 = wall[Int((Double(wall.count) * 0.95).rounded(.up)) - 1]
        let cpuP95 = cpu[Int((Double(cpu.count) * 0.95).rounded(.up)) - 1]
        print("Pulse e2e p95, keystroke→first results, dwell bypassed (40 runs): "
              + "wall \(String(format: "%.2f", wallP95)) ms, cpu \(String(format: "%.2f", cpuP95)) ms")
        XCTAssertLessThan(cpuP95, 50, "local pipeline must stay inside one frame's CPU budget")
        XCTAssertLessThan(wallP95, PerfBudget.loadScaledMilliseconds(250), "first results publish before the file index answers")
    }

    func testEndToEndKeystrokeToResultsIncludesDwell() async {
        let center = seededCenter("PulseE2EDwell", snippets: 12)
        defer { center.stop() }
        // Default 80 ms type-ahead dwell stays — this is the honest
        // user-visible keystroke→first-results number.
        var wall: [Double] = []
        for query in ["deploy", "settings", "clip", "zzzz", "deploy note 3",
                      "battery", "2+2", "deploy", "window", "snippet"] {
            wall.append(await waitForResults(center, query: query).millisecondsD)
        }
        wall.sort()
        let p95 = wall[Int((Double(wall.count) * 0.95).rounded(.up)) - 1]
        print("Pulse e2e p95, keystroke→first results, incl. 80 ms dwell (\(wall.count) runs): "
              + "\(String(format: "%.2f", p95)) ms")
        XCTAssertGreaterThan(p95, 50, "the deliberate dwell must actually be counted")
        XCTAssertLessThan(p95, PerfBudget.loadScaledMilliseconds(400), "keystroke→first results ≈ dwell + a few ms, nothing more")
    }

    func testSeededSnippetSurfacesThroughTheCenter() async {
        let domain = TestDefaults.make("PulsePipe")
        LauncherSnippets.save(
            [LauncherSnippet(title: "deploy checklist", text: "one two three")],
            to: domain.defaults
        )
        let center = LauncherCenter(defaults: domain.defaults)
        defer { center.stop() }
        center.clipItems = { [] }
        center.windowEntries = { [] }
        center.searchDwell = 0
        await waitForResults(center, query: "deploy checklist")
        XCTAssertTrue(center.flatItems.contains { $0.title == "deploy checklist" && $0.group == .snippets })
    }
}

// MARK: - Test conveniences

private extension Duration {
    /// Milliseconds as a plain Double for the printed percentiles.
    var millisecondsD: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}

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

@MainActor
extension LauncherTests {
    func testActivationFailureStaysOpenAndSaysWhatHappened() {
        let center = LauncherCenter(defaults: TestDefaults.make().defaults)
        let missing = LauncherItem(LauncherCandidate(id: "ghost", title: "Ghost App", symbol: "app",
                                                     group: .apps, kind: .app,
                                                     payload: .app(path: "/nonexistent-path/Ghost.app")), score: 0)
        center.activate(missing)
        XCTAssertNotNil(center.actionFailure, "a missing app must produce user-visible feedback")
        XCTAssertTrue(center.actionFailure?.contains("isn't there any more") == true,
                      "the message says what happened and how to recover")
        XCTAssertFalse(center.isOpen == false && center.actionFailure == nil,
                       "the panel must not silently close on failure")

        // Window activation against an app that is not running also fails loudly.
        let windowItem = LauncherItem(LauncherCandidate(id: "w", title: "GhostWindow", symbol: "app",
                                                        group: .windows, kind: .window,
                                                        payload: .window(owner: "definitely-not-running-app-xyz")), score: 0)
        center.activate(windowItem)
        XCTAssertNotNil(center.actionFailure)
    }

    func testEvaluatorGuardsDeepNestingUnaryErrorsAndNonFiniteInputs() async {
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic("-(1 / 0)").errorMessage, "Can’t divide by zero.")
        let nestedParens = String(repeating: "(", count: 120) + "1" + String(repeating: ")", count: 120)
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic(nestedParens).errorMessage, "Check the expression.")
        let nestedMinus = String(repeating: "-", count: 120) + "1"
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic(nestedMinus).errorMessage, "Check the expression.")
        let hugeLiteral = "1" + String(repeating: "0", count: 400) + " + 1"
        XCTAssertEqual(LauncherEvaluator.evaluateArithmetic(hugeLiteral).errorMessage, "Check the expression.")

        XCTAssertNil(LauncherEvaluator.parseConversion("inf km to m"))
        XCTAssertNil(LauncherEvaluator.parseConversion("nan usd to eur"))
        XCTAssertNil(LauncherUnitTable.convert(1e308, from: "km", to: "mm"))
        let overflowCurrency = await LauncherEvaluator.evaluate(query: "1e308 usd to eur", rateProvider: { _, _ in 10 })
        XCTAssertEqual(overflowCurrency?.errorMessage, LauncherEvaluator.currencyUnavailableMessage)
    }

    /// The snapshot renderer seeds Pulse with fixed rows. A focused TextField
    /// can write its binding back (the same query string), which used to start
    /// a real search — settings-only rows, then Spotlight — and replace the
    /// fixture mid-render.
    func testLauncherPreviewFixtureSurvivesAFieldWriteBack() {
        let defaults = TestDefaults.make().defaults
        let center = LauncherCenter(defaults: defaults, appRecordsLoader: { [] })
        center.clipItems = { [] }
        center.windowEntries = { [] }
        let candidates = [
            LauncherCandidate(id: "droppy", title: "Droppy Local", subtitle: "Application",
                              symbol: "app.fill", group: .apps, kind: .app,
                              payload: .app(path: "/Applications/Droppy Local.app")),
            LauncherCandidate(id: "dropbox", title: "Dropbox", subtitle: "Application",
                              symbol: "app.fill", group: .apps, kind: .app,
                              payload: .app(path: "/Applications/Dropbox.app")),
        ]
        center.seedForPreview(
            sections: LauncherSources.grouped(LauncherRanking.ranked(candidates, query: "dro")),
            query: "dro"
        )
        let before = center.sections.flatMap(\.items).map(\.title)
        XCTAssertEqual(before, ["Dropbox", "Droppy Local"])

        center.setQuery("dro")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertEqual(center.sections.flatMap(\.items).map(\.title), before,
                       "a field write-back must not replace the fixture rows")
        TestDefaults.removeAll()
    }
}

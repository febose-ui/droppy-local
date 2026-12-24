import AppKit
import XCTest
@testable import DroppyApp

/// The runtime energy probe is measurement infrastructure, so its tests pin
/// the fail-closed gate, the exact cross-process action allowlist, timer
/// accounting and the restored page-switch commit emission.
final class PerfRuntimeEnergyProbeTests: XCTestCase {
    private let armed: [String: String] = [
        "DROPPY_PERF_PROBE": "1",
        "DROPPY_PERF_PROBE_ISOLATED": "1",
        "DROPPY_VALIDATION_LOG": "/tmp/runtime-energy-probe",
    ]

    func testProbeIsNeverEnabledInARealLaunch() {
        XCTAssertFalse(RuntimeEnergyProbe.isEnabled(isolated: false, environment: armed))
    }

    func testProbeRequiresBothIsolatedOptInsAndALog() {
        XCTAssertTrue(RuntimeEnergyProbe.isEnabled(isolated: true, environment: armed))
        for key in ["DROPPY_PERF_PROBE", "DROPPY_PERF_PROBE_ISOLATED", "DROPPY_VALIDATION_LOG"] {
            var environment = armed
            environment[key] = nil
            XCTAssertFalse(RuntimeEnergyProbe.isEnabled(isolated: true, environment: environment), key)
        }
        var emptyLog = armed
        emptyLog["DROPPY_VALIDATION_LOG"] = ""
        XCTAssertFalse(RuntimeEnergyProbe.isEnabled(isolated: true, environment: emptyLog))
    }

    func testNotificationAndActionFileNamesAreStable() {
        XCTAssertEqual(RuntimeEnergyProbe.notificationName, "droppy.probeRuntimeEnergy")
        XCTAssertEqual(RuntimeEnergyProbe.actionFileName, "runtime-energy-action")
        XCTAssertEqual(
            RuntimeEnergyProbe.actionURL(root: URL(fileURLWithPath: "/tmp/DroppyReview-test")).path,
            "/tmp/DroppyReview-test/runtime-energy-action"
        )
        XCTAssertNotEqual(RuntimeEnergyProbe.notificationName, PageSwitchProbe.notificationName)
    }

    func testTransformFixtureIsSeparateFromActionFileAndCreatedOnce() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyReview-Fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let actionURL = RuntimeEnergyProbe.actionURL(root: root)
        let fixtureURL = RuntimeEnergyProbe.ensureTransformFixture(root: root)
        XCTAssertNotEqual(fixtureURL.path, actionURL.path)
        XCTAssertEqual(fixtureURL.lastPathComponent, RuntimeEnergyProbe.transformFixtureFileName)
        XCTAssertEqual(try String(contentsOf: fixtureURL, encoding: .utf8), "transform-probe-fixture\n")

        try Data("transform-close\n".utf8).write(to: actionURL)
        XCTAssertEqual(try String(contentsOf: fixtureURL, encoding: .utf8), "transform-probe-fixture\n")
        try Data("custom".utf8).write(to: fixtureURL)
        XCTAssertEqual(try String(contentsOf: RuntimeEnergyProbe.ensureTransformFixture(root: root), encoding: .utf8), "custom")
    }

    func testActionParsingAcceptsOnlyTheProbeAllowlist() {
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "reset"), .reset)
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "collapse\n"), .collapse)
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "page:agents"), .page(.agents))
        XCTAssertEqual(RuntimeEnergyProbe.action(from: " page:shelf "), .page(.shelf))
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "basket"), .presentBasket)
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "basket-close"), .dismissBasket)
        let windowActions: [(String, RuntimeEnergyProbe.Action)] = [
            ("settings-open", .openSettings), ("settings-close", .closeSettings),
            ("intro-open", .openIntro), ("intro-close", .closeIntro),
            ("whatsnew-open", .openWhatsNew), ("whatsnew-close", .closeWhatsNew),
            ("lock-open", .openLockPlayer), ("lock-close", .closeLockPlayer),
            ("transform-open", .openTransform), ("transform-close", .closeTransform),
            ("floating-open", .openFloatingPlayer), ("floating-close", .closeFloatingPlayer),
            ("launcher-open", .openLauncher), ("launcher-close", .closeLauncher),
            ("command-open", .openCommandCenter), ("command-close", .closeCommandCenter),
        ]
        for (raw, expected) in windowActions {
            XCTAssertEqual(RuntimeEnergyProbe.action(from: raw), expected, raw)
            XCTAssertEqual(RuntimeEnergyProbe.action(from: expected.logName), expected, expected.logName)
        }
        XCTAssertEqual(RuntimeEnergyProbe.action(from: "snapshot:page-agents"), .snapshot("page-agents"))
        for raw in ["", "open", "page:music", "page:agents;rm", "snapshot:../x", "snapshot:page agents", "basket;open"] {
            XCTAssertNil(RuntimeEnergyProbe.action(from: raw), raw)
        }
    }

    func testTimerRegistryCountsOnlyLiveTimersAndBackgroundTickers() {
        let registry = RuntimeTimerRegistry(enabled: true)
        let timer = Timer(timeInterval: 60, repeats: true) { _ in }
        registry.track(timer, label: "test.timer")
        let token = registry.trackBackground(label: "test.background")
        var snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.total, 2)
        XCTAssertEqual(snapshot.labels["test.timer"], 1)
        XCTAssertEqual(snapshot.labels["test.background"], 1)

        timer.invalidate()
        snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.total, 1)
        XCTAssertNil(snapshot.labels["test.timer"])

        registry.untrackBackground(token)
        snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.total, 0)
        XCTAssertTrue(snapshot.labels.isEmpty)
    }

    func testDisabledTimerRegistryDoesNoWork() {
        let registry = RuntimeTimerRegistry(enabled: false)
        let timer = Timer(timeInterval: 60, repeats: true) { _ in }
        registry.track(timer, label: "test.timer")
        XCTAssertNil(registry.trackBackground(label: "test.background"))
        XCTAssertEqual(registry.snapshot(), RuntimeTimerRegistry.Snapshot(total: 0, labels: [:]))
        timer.invalidate()
    }

    func testRunLoopSampleFieldsReportRatesAndTimerInventory() throws {
        let fields = MainRunLoopActivityProbe.fields(
            state: "collapsed",
            duration: 10,
            wakeups: 20,
            timerBatches: 5,
            sourceBatches: 30,
            commitPasses: 40,
            busyTurns: 18,
            busyMilliseconds: 12.5,
            maximumBusyMilliseconds: 3.25,
            timers: RuntimeTimerRegistry.Snapshot(total: 2, labels: ["a": 1, "b": 1])
        )
        XCTAssertEqual(fields["state"], "collapsed")
        XCTAssertEqual(fields["duration_s"], "10.000")
        XCTAssertEqual(fields["main_wakeups_per_s"], "2.0000")
        XCTAssertEqual(fields["timer_batches_per_s"], "0.5000")
        XCTAssertEqual(fields["source_batches_per_s"], "3.0000")
        XCTAssertEqual(fields["commit_passes_per_s"], "4.0000")
        XCTAssertEqual(fields["busy_ms_total"], "12.500")
        XCTAssertEqual(fields["busy_ms_max"], "3.250")
        XCTAssertEqual(fields["timers_registered"], "2")
        XCTAssertEqual(fields["direct_display_links"], "0")
        let labels = try XCTUnwrap(JSONSerialization.jsonObject(with: Data((fields["timer_labels"] ?? "").utf8)) as? [String: Int])
        XCTAssertEqual(labels["a"], 1)
        XCTAssertEqual(labels["b"], 1)
    }

    func testPageSwitchCommitObserverIsInstalledWhenTheRealTabChanges() throws {
        let source = try String(contentsOf: sourceURL("Sources/DroppyApp/Views/NotchHUDView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains(".onChange(of: tab)"), "the probe must follow the real page state")
        XCTAssertTrue(source.contains("ValidationRecorder.pageSwitchCommitted(tab: switchedTab)"))
        XCTAssertTrue(source.contains("CFRunLoopActivity.beforeWaiting.rawValue"))
    }

    func testNoDirectDisplayLinkIsConstructed() throws {
        let root = sourceRoot()
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            XCTFail("missing Sources/DroppyApp")
            return
        }
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(source.contains("CADisplayLink("), file.lastPathComponent)
            XCTAssertFalse(source.contains("CVDisplayLinkCreate"), file.lastPathComponent)
        }
    }

    @MainActor
    func testIsolatedBasketPresentationStaysOffscreen() {
        let frame = BasketPanel.frame(
            of: BasketPanel.fullSize,
            centredOn: NSPoint(x: 500, y: 500),
            isolated: true
        )
        XCTAssertEqual(frame.origin.x, -10000)
        XCTAssertEqual(frame.origin.y, -10000)
    }

    private func sourceRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp", isDirectory: true)
    }

    private func sourceURL(_ relative: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relative)
    }
    /// Regression guard for the event-driven pointer followup design: active
    /// tracking must not reinstall the old 25Hz repeating timer, and every
    /// time-based behavior has a one-shot followup path.
    func testActivePointerTrackingDoesNotInstallARepeatingTimer() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Windows/NotchPanel+Pointer.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("guard interval == Self.idlePointerInterval else { return }"))
        XCTAssertTrue(source.contains("scheduleHoverFollowup"))
        XCTAssertTrue(source.contains("schedulePointerGraceFollowup"))
        XCTAssertTrue(source.contains("scheduleInteractionRecheck"))
        XCTAssertFalse(source.contains("Timer(timeInterval: Self.activePointerInterval"))
        XCTAssertFalse(source.contains("repeating: Self.activePointerInterval"))
    }

    @MainActor
    func testRepeatedDestinationRequestsAdvanceTheirCleanupGeneration() {
        let island = IslandState()
        let initial = island.destinationGeneration
        island.destination = .page(.today)
        let first = island.destinationGeneration
        island.destination = .page(.today)
        XCTAssertEqual(first, initial + 1)
        XCTAssertEqual(island.destinationGeneration, first + 1)
    }

}

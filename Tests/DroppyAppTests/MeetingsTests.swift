import Foundation
import os
import XCTest
@testable import DroppyApp

/// Pure checks for meeting detection and controls. No live window list, no
/// AppleScript and no permission prompt is used here — the lead does the live
/// check. Setting-backed tests use throwaway preference domains.
final class MeetingsTests: XCTestCase {
    private let reference = Date(timeIntervalSince1970: 1_700_000_000)

    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: Detection from fixtures

    func testDetectsNativeZoomWindowWithRunningProcessAsTarget() {
        let evidence = CallDetector.Evidence(
            processNames: ["zoom.us", "Finder"],
            windows: [WindowEntry(number: 1, owner: "zoom.us", title: "Weekly standup")]
        )
        let session = CallDetector.detect(evidence, now: reference)
        XCTAssertEqual(session?.provider, .zoom)
        XCTAssertEqual(session?.title, "Weekly standup")
        XCTAssertEqual(session?.targetProcess, "zoom.us")
        XCTAssertEqual(session?.providerName, "Zoom")
        XCTAssertEqual(session?.elapsed(now: reference.addingTimeInterval(61)), 61)
    }

    func testGenericNativeTitleIsNotMistakenForAMeetingTopic() {
        let evidence = CallDetector.Evidence(windows: [
            WindowEntry(number: 2, owner: "zoom.us", title: "Zoom"),
            WindowEntry(number: 3, owner: "Microsoft Teams", title: "Microsoft Teams"),
        ])
        XCTAssertEqual(CallDetector.detect(evidence)?.title, "Zoom Meeting")
        let teamsOnly = CallDetector.Evidence(windows: [evidence.windows[1]])
        XCTAssertEqual(CallDetector.detect(teamsOnly)?.title, "Microsoft Teams Meeting")
    }

    func testDetectsBrowserMeetAndTeamsWebTab() {
        let meet = CallDetector.Evidence(windows: [
            WindowEntry(number: 4, owner: "Google Chrome", title: "Project sync - Google Meet - Google Chrome"),
        ])
        let meetSession = CallDetector.detect(meet, now: reference)
        XCTAssertEqual(meetSession?.provider, .googleMeet)
        XCTAssertEqual(meetSession?.title, "Project sync - Google Meet")
        XCTAssertEqual(meetSession?.targetProcess, "Google Chrome")

        let teamsWeb = CallDetector.Evidence(windows: [
            WindowEntry(number: 5, owner: "Microsoft Edge", title: "Standup | Microsoft Teams"),
        ])
        XCTAssertEqual(CallDetector.detect(teamsWeb)?.provider, .teams)
        XCTAssertEqual(CallDetector.detect(teamsWeb)?.targetProcess, "Microsoft Edge")
    }

    func testNativeAppWinsOverStaleBrowserTab() {
        let evidence = CallDetector.Evidence(windows: [
            WindowEntry(number: 6, owner: "Safari", title: "Old standup - Google Meet - Safari"),
            WindowEntry(number: 7, owner: "zoom.us", title: "Design review"),
        ])
        XCTAssertEqual(CallDetector.detect(evidence)?.provider, .zoom)
    }

    func testRunningProcessAloneIsNotClaimedAsAnActiveCall() {
        let evidence = CallDetector.Evidence(processNames: ["zoom.us", "Microsoft Teams"], windows: [])
        XCTAssertNil(CallDetector.detect(evidence))
    }

    func testUnrelatedWindowIsIgnored() {
        let evidence = CallDetector.Evidence(windows: [
            WindowEntry(number: 8, owner: "Finder", title: "Downloads"),
            WindowEntry(number: 9, owner: "Google Chrome", title: "Documentation - Google Chrome"),
        ])
        XCTAssertNil(CallDetector.detect(evidence))
    }


    // MARK: Monitor ownership

    /// Closing the monitor while its sampler is in flight must not publish a
    /// call afterwards. The poll task is owned by the monitor, holds it only
    /// weakly across suspension, and checks cancellation before publishing.
    @MainActor
    func testMonitorOwnerCloseCancelsInFlightSampleWithoutLatePublication() async {
        let samplerStarted = OSAllocatedUnfairLock(initialState: false)
        let published = OSAllocatedUnfairLock(initialState: 0)
        let session = fixtureSession(.zoom)
        let observer = NotificationCenter.default.addObserver(forName: CallEvents.statusChanged, object: nil, queue: .main) { _ in
            published.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        var monitor: CallMonitor? = CallMonitor(sampler: {
            samplerStarted.withLock { $0 = true }
            try? await Task.sleep(nanoseconds: 120_000_000)
            return session
        })
        monitor?.start(interval: 60)

        let deadline = Date().addingTimeInterval(1)
        while !samplerStarted.withLock({ $0 }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(samplerStarted.withLock { $0 }, "the injected sampler must be in flight")

        monitor = nil
        try? await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(published.withLock { $0 }, 0, "a sample finishing after owner close must not publish")
    }

    /// `stop()` is the explicit service close path: cancellation is checked
    /// after the sampler returns, so even a cancellation-ignoring probe cannot
    /// produce a late call card.
    @MainActor
    func testMonitorStopCancelsInFlightSampleWithoutLatePublication() async {
        let samplerStarted = OSAllocatedUnfairLock(initialState: false)
        let published = OSAllocatedUnfairLock(initialState: 0)
        let session = fixtureSession(.zoom)
        let observer = NotificationCenter.default.addObserver(forName: CallEvents.statusChanged, object: nil, queue: .main) { _ in
            published.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let monitor = CallMonitor(sampler: {
            samplerStarted.withLock { $0 = true }
            try? await Task.sleep(nanoseconds: 120_000_000)
            return session
        })
        monitor.start(interval: 60)

        let deadline = Date().addingTimeInterval(1)
        while !samplerStarted.withLock({ $0 }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(samplerStarted.withLock { $0 }, "the injected sampler must be in flight")

        monitor.stop()
        try? await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(published.withLock { $0 }, 0, "stop must suppress the in-flight sample")
    }

    // MARK: Capability maps

    func testDriveableProvidersExposeAllFourControls() {
        for provider in [CallProvider.zoom, .teams, .googleMeet] {
            let capabilities = CallControlMap.capabilities(for: provider)
            XCTAssertFalse(capabilities.isEntirelyUnavailable)
            for control in CallControl.allCases {
                XCTAssertNil(capabilities.availability(for: control).unavailableReason,
                             "\(provider) \(control) should be driveable")
            }
        }
    }

    func testUnknownAndWebexAreLabelledNotControllableWithAReason() {
        for provider in [CallProvider.webex, .unknown] {
            let capabilities = CallControlMap.capabilities(for: provider)
            XCTAssertTrue(capabilities.isEntirelyUnavailable)
            for control in CallControl.allCases {
                let reason = capabilities.availability(for: control).unavailableReason
                XCTAssertNotNil(reason, "\(provider) \(control) must have a reason")
                XCTAssertFalse(reason!.isEmpty)
            }
        }

        let (_, defaults) = TestDefaults.make()
        let session = fixtureSession(.webex)
        let result = CallControlExecutor(defaults: defaults).perform(.mute, on: session)
        guard case .unavailable(let text) = result else {
            return XCTFail("Webex controls must be reported unavailable")
        }
        XCTAssertTrue(text.hasPrefix(CallControlMap.notControllable))
        XCTAssertTrue(text.contains("Webex"))
    }

    func testMeetingLinksClassificationIsPureAndCarriesCapabilities() {
        let meet = URL(string: "https://meet.google.com/abc-defg-hij")!
        let classification = MeetingLinks.classify(meet)
        XCTAssertEqual(classification?.provider, .googleMeet)
        XCTAssertEqual(classification?.providerName, "Google Meet")
        XCTAssertNil(classification?.capabilities.availability(for: .camera).unavailableReason)
        XCTAssertNil(MeetingLinks.classify(URL(string: "https://example.com/meet.google.com")!))
    }

    // MARK: Safe AppleScript construction

    func testAppleScriptQuotingEscapesAndStripsNewlines() {
        XCTAssertEqual(AppleScriptBuilder.quote("plain"), "\"plain\"")
        XCTAssertEqual(AppleScriptBuilder.quote("a\"b\\c"), "\"a\\\"b\\\\c\"")
        XCTAssertEqual(AppleScriptBuilder.quote("a\nb\rc"), "\"abc\"")
        XCTAssertEqual(AppleScriptBuilder.modifiers(Keystroke(key: "a")), "")
        XCTAssertEqual(
            AppleScriptBuilder.modifiers(Keystroke(key: "a", command: true, shift: true, option: true, control: true)),
            "command down, shift down, option down, control down"
        )
    }

    func testKeystrokeScriptQuotesTheProcessAndListsModifiers() {
        let script = AppleScriptBuilder.keystrokeScript(
            process: "My \"App\"",
            key: Keystroke(key: "a", command: true, shift: true)
        )
        XCTAssertTrue(script.contains("tell application \"System Events\""))
        XCTAssertTrue(script.contains("tell process \"My \\\"App\\\"\""))
        XCTAssertTrue(script.contains("keystroke \"a\" using {command down, shift down}"))
    }

    // MARK: No side effects without an explicit action

    func testJoinOnlyHappensThroughExplicitOpen() {
        var opened: [URL] = []
        let meeting = URL(string: "https://zoom.us/j/123")!
        let other = URL(string: "https://example.com/agenda")!

        MeetingLinks.open(other) { opened.append($0) }
        XCTAssertTrue(opened.isEmpty)

        // Detecting and classifying must never open a link.
        XCTAssertNotNil(MeetingLinks.classify(meeting))
        XCTAssertTrue(opened.isEmpty)

        MeetingLinks.open(meeting) { opened.append($0) }
        XCTAssertEqual(opened, [meeting])
    }

    func testNoControlRunsUntilAnExplicitClickAndTheFeatureIsOn() {
        let (_, defaults) = TestDefaults.make()
        var scripts: [String] = []
        var opened: [CallPermission] = []
        let executor = CallControlExecutor(
            defaults: defaults,
            isEnabled: { CallSettings.controlsEnabled($0) },
            accessibilityGranted: { true },
            openPermissionSettings: { opened.append($0) },
            runScript: { source in
                scripts.append(source)
                return .success
            }
        )
        let session = fixtureSession(.zoom)

        // Pure inspection runs nothing.
        XCTAssertNil(session.capabilities.availability(for: .mute).unavailableReason)
        XCTAssertTrue(scripts.isEmpty)

        // Feature off: the click reports how to enable it and runs nothing.
        XCTAssertEqual(executor.perform(.mute, on: session), .featureOff)
        XCTAssertTrue(scripts.isEmpty)
        XCTAssertTrue(opened.isEmpty)

        // Owner turns it on; one explicit click sends exactly one shortcut.
        CallSettings.setControlsEnabled(true, defaults)
        XCTAssertEqual(executor.perform(.mute, on: session), .ran(.mute))
        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(scripts[0].contains("keystroke \"a\" using {command down, shift down}"))
    }

    func testPermissionIsRequestedOnlyAfterTheOwnerEnablesControls() {
        let (_, defaults) = TestDefaults.make()
        CallSettings.setControlsEnabled(true, defaults)
        var opened: [CallPermission] = []
        var runs = 0
        let executor = CallControlExecutor(
            defaults: defaults,
            accessibilityGranted: { false },
            openPermissionSettings: { opened.append($0) },
            runScript: { _ in
                runs += 1
                return .success
            }
        )

        XCTAssertEqual(executor.perform(.camera, on: fixtureSession(.zoom)), .needsPermission(.accessibility))
        XCTAssertEqual(opened, [.accessibility])
        XCTAssertEqual(runs, 0)
    }

    func testDeniedAutomationIsReportedWithoutPretendingTheKeyWasSent() {
        let (_, defaults) = TestDefaults.make()
        CallSettings.setControlsEnabled(true, defaults)
        var opened: [CallPermission] = []
        let executor = CallControlExecutor(
            defaults: defaults,
            accessibilityGranted: { true },
            openPermissionSettings: { opened.append($0) },
            runScript: { _ in .denied }
        )

        XCTAssertEqual(executor.perform(.share, on: fixtureSession(.teams)), .needsPermission(.automation))
        XCTAssertEqual(opened, [.automation])
    }

    // MARK: Fixtures

    private func fixtureSession(_ provider: CallProvider) -> CallSession {
        let capabilities = CallControlMap.capabilities(for: provider)
        return CallSession(
            provider: provider,
            title: "Test call",
            targetProcess: capabilities.defaultTarget ?? "Test",
            startedAt: reference,
            capabilities: capabilities
        )
    }
}

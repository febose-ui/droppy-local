import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class TimerDropletViewTests: XCTestCase {
    override func tearDown() {
        L10n.applyOverride(nil)
        TestDefaults.removeAll()
        super.tearDown()
    }

    private struct Fixture {
        let name: String
        let phase: TimerPhase
        let remaining: Double
        let phaseDuration: Double
        let isRunning: Bool
        let completedFocusBlocks: Int

        var countdownText: String { TimerDropletLogic.format(remaining) }
    }

    private struct BaselineTimerDropletContent: View {
        let fixture: Fixture

        var body: some View {
            DropletHostView(title: L10n.s("Timer"), symbol: "timer", subtitle: fixture.phase.label) {
                VStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(TimerPhase.allCases, id: \.self) { phase in
                            Button { } label: {
                                Text(phase.label)
                                    .font(DroppyUI.font(10, .semibold))
                                    .foregroundStyle(fixture.phase == phase ? DroppyUI.text : DroppyUI.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(fixture.phase == phase ? Color.white.opacity(0.12) : Color.white.opacity(0.04),
                                                in: Capsule())
                            }
                            .buttonStyle(DroppyPressStyle())
                        }
                        Spacer(minLength: 0)
                    }

                    Text(fixture.countdownText)
                        .font(DroppyUI.number(34, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .frame(maxWidth: .infinity)

                    HStack(spacing: 8) {
                        Button { } label: {
                            Image(systemName: fixture.isRunning ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 40, height: 34)
                                .background(DroppyUI.accent.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(.white)
                        }
                        Button { } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 40, height: 34)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(DroppyUI.text)
                        }
                        Spacer(minLength: 0)
                        Text(L10n.f("%lld done", fixture.completedFocusBlocks))
                            .font(DroppyUI.font(10))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            }
        }
    }

    private final class ActionCounts {
        var phases: [TimerPhase] = []
        var toggles = 0
        var resets = 0
    }

    private var fixtures: [Fixture] {
        [
            Fixture(name: "idle", phase: .focus, remaining: 1500, phaseDuration: 1500, isRunning: false, completedFocusBlocks: 0),
            Fixture(name: "running", phase: .focus, remaining: 1477, phaseDuration: 1500, isRunning: true, completedFocusBlocks: 0),
            Fixture(name: "paused", phase: .focus, remaining: 751, phaseDuration: 1500, isRunning: false, completedFocusBlocks: 1),
        ]
    }

    func testPrimaryActionUsesObservableRunningAndPartialPhaseState() {
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: true, remaining: 1500, phaseDuration: 1500), .pause)
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: true, remaining: 1, phaseDuration: 1500), .pause)
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: false, remaining: 1500, phaseDuration: 1500), .start)
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: false, remaining: 1499.999, phaseDuration: 1500), .resume)
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: false, remaining: 1, phaseDuration: 1500), .resume)
        XCTAssertEqual(
            TimerDropletPresentation.primaryAction(isRunning: false, remaining: 1501, phaseDuration: 1500),
            .resume,
            "a saved remainder can exceed the duration after its setting changes, but toggle still resumes it"
        )
        XCTAssertEqual(TimerDropletPresentation.primaryAction(isRunning: false, remaining: 0, phaseDuration: 1500), .start)
    }

    func testPausedRemainderAboveChangedDurationStillResumes() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.timer)
        defaults.set(25, forKey: DropletKeys.timerFocusMinutes)
        let service = TimerDropletService(defaults: defaults)
        service.toggle()
        XCTAssertTrue(service.isRunning)

        defaults.set(1, forKey: DropletKeys.timerFocusMinutes)
        service.settingsChanged()
        service.toggle()
        XCTAssertFalse(service.isRunning)
        XCTAssertGreaterThan(service.remaining, 60)

        let action = TimerDropletPresentation.primaryAction(
            isRunning: service.isRunning,
            remaining: service.remaining,
            phaseDuration: TimerDropletPresentation.phaseDuration(for: service.phase, defaults: defaults)
        )
        XCTAssertEqual(action, .resume)
        service.toggle()
        XCTAssertTrue(service.isRunning)
        service.toggle()
        XCTAssertFalse(service.isRunning)
    }

    func testPhaseDurationMatchesServiceSettingsAndClamps() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.timer)
        defaults.set(10, forKey: DropletKeys.timerFocusMinutes)
        defaults.set(6, forKey: DropletKeys.timerShortMinutes)
        defaults.set(20, forKey: DropletKeys.timerLongMinutes)
        let service = TimerDropletService(defaults: defaults)

        for (phase, expected) in [(TimerPhase.focus, 600.0), (.shortBreak, 360.0), (.longBreak, 1200.0)] {
            XCTAssertEqual(TimerDropletPresentation.phaseDuration(for: phase, defaults: defaults), expected)
            service.selectPhase(phase)
            XCTAssertEqual(service.remaining, expected)
        }

        defaults.set(0, forKey: DropletKeys.timerFocusMinutes)
        defaults.set(99999, forKey: DropletKeys.timerShortMinutes)
        XCTAssertEqual(TimerDropletPresentation.phaseDuration(for: .focus, defaults: defaults), 60)
        XCTAssertEqual(TimerDropletPresentation.phaseDuration(for: .shortBreak, defaults: defaults), 24 * 3600)
    }

    func testViewActionsCallExistingServiceMethodsWithoutPhaseCompletion() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.timer)
        defaults.set(10, forKey: DropletKeys.timerFocusMinutes)
        let service = TimerDropletService(defaults: defaults)
        var completions: [TimerPhase] = []
        var ticks = 0
        service.onPhaseComplete = { completions.append($0) }
        service.onTick = { _ in ticks += 1 }
        let view = TimerDropletView(service: service)

        view.actions.selectPhase(.shortBreak)
        XCTAssertEqual(service.phase, .shortBreak)
        XCTAssertEqual(service.remaining, 300)
        XCTAssertFalse(service.isRunning)

        view.actions.toggle()
        XCTAssertTrue(service.isRunning)
        view.actions.toggle()
        XCTAssertFalse(service.isRunning)
        XCTAssertLessThan(service.remaining, 300)

        view.actions.reset()
        let fresh = TimerDropletService(defaults: defaults)
        XCTAssertEqual(service.phase, .focus)
        XCTAssertEqual(service.phase, fresh.phase)
        XCTAssertEqual(service.remaining, 600)
        XCTAssertEqual(service.remaining, fresh.remaining)
        XCTAssertEqual(service.completedFocusBlocks, 0)
        XCTAssertEqual(service.completedFocusBlocks, fresh.completedFocusBlocks)
        XCTAssertFalse(service.isRunning)
        XCTAssertEqual(
            TimerDropletPresentation.primaryAction(
                isRunning: service.isRunning,
                remaining: service.remaining,
                phaseDuration: TimerDropletPresentation.phaseDuration(for: service.phase, defaults: defaults)
            ),
            .start,
            "reset converges to the same observable state as a fresh idle timer"
        )
        XCTAssertEqual(completions, [])
        XCTAssertGreaterThan(ticks, 0)
    }

    func testRenderingIdleViewDoesNotStartTimerOrNotify() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.timer)
        let service = TimerDropletService(defaults: defaults)
        var completions = 0
        var ticks = 0
        service.onPhaseComplete = { _ in completions += 1 }
        service.onTick = { _ in ticks += 1 }

        try render(TimerDropletView(service: service), width: 432, height: 220)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertFalse(service.isRunning)
        XCTAssertEqual(service.remaining, 1500)
        XCTAssertEqual(completions, 0)
        XCTAssertEqual(ticks, 0)
    }

    func testRenderingPureFixtureNeverInvokesControls() throws {
        let counts = ActionCounts()
        let actions = TimerDropletActions(
            selectPhase: { counts.phases.append($0) },
            toggle: { counts.toggles += 1 },
            reset: { counts.resets += 1 }
        )
        for fixture in fixtures {
            let content = TimerDropletContent(
                phase: fixture.phase,
                remaining: fixture.remaining,
                phaseDuration: fixture.phaseDuration,
                countdownText: fixture.countdownText,
                isRunning: fixture.isRunning,
                completedFocusBlocks: fixture.completedFocusBlocks,
                actions: actions
            )
            try render(content, width: 320, height: 220)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(counts.phases, [])
        XCTAssertEqual(counts.toggles, 0)
        XCTAssertEqual(counts.resets, 0)
    }

    func testTimerAccessibilityAndHitTargetContract() throws {
        let source = try sourceFile("Sources/DroppyApp/Views/Droplets/TimerDropletView.swift")
        XCTAssertTrue(source.contains(".accessibilityAddTraits(selected ? .isSelected : [])"))
        XCTAssertTrue(source.contains(".accessibilityAddTraits(.updatesFrequently)"))
        XCTAssertTrue(source.contains(".accessibilityLabel(L10n.s(\"Time remaining\"))"))
        XCTAssertTrue(source.contains(".frame(maxWidth: .infinity, minHeight: 28)"))
        XCTAssertTrue(source.contains(".frame(maxWidth: .infinity, minHeight: 34)"))
        XCTAssertTrue(source.contains(".frame(minWidth: 74, minHeight: 34)"))
        XCTAssertTrue(source.contains(".contentShape(Capsule())"))
        XCTAssertFalse(source.contains("accessibilityLiveRegion"))
        XCTAssertFalse(source.contains("AccessibilityAnnouncement"))
        XCTAssertFalse(source.contains("focusEffectDisabled"))
        XCTAssertFalse(source.contains(".focusable(false"))
        XCTAssertEqual(source.components(separatedBy: "Button {").count - 1, 3)
        XCTAssertEqual(source.components(separatedBy: ".buttonStyle(DroppyPressStyle())").count - 1, 3)

        guard let controlToggleIndex = source.range(of: "Button { actions.toggle() }"),
              let controlResetIndex = source.range(of: "Button { actions.reset() }") else {
            return XCTFail("Timer control buttons are missing")
        }
        XCTAssertLessThan(controlToggleIndex.lowerBound, controlResetIndex.lowerBound)

        guard let selectIndex = source.range(of: "selectPhase: { _ = service.selectPhase($0) }"),
              let toggleIndex = source.range(of: "toggle: { service.toggle() }"),
              let resetIndex = source.range(of: "reset: { service.reset() }") else {
            return XCTFail("TimerDropletView action wiring is missing")
        }
        XCTAssertLessThan(selectIndex.lowerBound, toggleIndex.lowerBound)
        XCTAssertLessThan(toggleIndex.lowerBound, resetIndex.lowerBound)
    }

    func testNewTimerStringsResolveInEnglishAndEuropeanPortuguese() {
        L10n.applyOverride("en")
        XCTAssertEqual(L10n.s("Completed focus blocks"), "Completed focus blocks")
        XCTAssertEqual(L10n.s("Time remaining"), "Time remaining")
        XCTAssertEqual(TimerDropletPrimaryAction.start.title, "Start")
        XCTAssertEqual(TimerDropletPrimaryAction.pause.title, "Pause")
        XCTAssertEqual(TimerDropletPrimaryAction.resume.title, "Resume")

        L10n.applyOverride("pt-PT")
        XCTAssertEqual(L10n.s("Completed focus blocks"), "Blocos de concentração concluídos")
        XCTAssertEqual(L10n.s("Time remaining"), "Tempo restante")
        XCTAssertEqual(TimerDropletPrimaryAction.start.title, "Iniciar")
        XCTAssertEqual(TimerDropletPrimaryAction.pause.title, "Pausar")
        XCTAssertEqual(TimerDropletPrimaryAction.resume.title, "Retomar")
    }

    func testEnglishAndPortugueseRenderAtCompactAndDefaultWidths() throws {
        for language in ["en", "pt-PT"] {
            L10n.applyOverride(language)
            for width in [320.0, 432.0] as [CGFloat] {
                for fixture in fixtures {
                    let png = try renderPNG(currentContent(fixture, actions: inactiveActions()), width: width, height: 220)
                    XCTAssertGreaterThan(png.count, 2_000, "\(language) \(fixture.name) at \(width) rendered blank")
                }
            }
        }
    }

    func testRenderMatchedBeforeAfterEvidence() throws {
        guard let output = ProcessInfo.processInfo.environment["DROPPY_TIMER_EVIDENCE_DIR"] else {
            throw XCTSkip("set DROPPY_TIMER_EVIDENCE_DIR to render Timer evidence")
        }
        let root = URL(fileURLWithPath: output, isDirectory: true)
        let before = root.appendingPathComponent("before", isDirectory: true)
        let after = root.appendingPathComponent("after", isDirectory: true)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: after, withIntermediateDirectories: true)
        let counts = ActionCounts()
        let actions = TimerDropletActions(
            selectPhase: { counts.phases.append($0) },
            toggle: { counts.toggles += 1 },
            reset: { counts.resets += 1 }
        )

        for language in ["en", "pt-PT"] {
            L10n.applyOverride(language)
            for width in [320.0, 432.0] as [CGFloat] {
                for fixture in fixtures {
                    let stem = "\(language)-\(fixture.name)-\(Int(width)).png"
                    try render(
                        evidenceView(BaselineTimerDropletContent(fixture: fixture), width: width),
                        width: width,
                        height: 220,
                        to: before.appendingPathComponent("before-\(stem)")
                    )
                    try render(
                        evidenceView(currentContent(fixture, actions: actions), width: width),
                        width: width,
                        height: 220,
                        to: after.appendingPathComponent("after-\(stem)")
                    )
                }
            }
        }
        L10n.applyOverride(nil)
        XCTAssertEqual(counts.phases, [])
        XCTAssertEqual(counts.toggles, 0)
        XCTAssertEqual(counts.resets, 0)
    }

    private func inactiveActions() -> TimerDropletActions {
        TimerDropletActions(selectPhase: { _ in }, toggle: { }, reset: { })
    }

    private func currentContent(_ fixture: Fixture, actions: TimerDropletActions) -> TimerDropletContent {
        TimerDropletContent(
            phase: fixture.phase,
            remaining: fixture.remaining,
            phaseDuration: fixture.phaseDuration,
            countdownText: fixture.countdownText,
            isRunning: fixture.isRunning,
            completedFocusBlocks: fixture.completedFocusBlocks,
            actions: actions
        )
    }

    private func evidenceView<V: View>(_ content: V, width: CGFloat) -> some View {
        content
            .frame(width: width, height: 220, alignment: .top)
            .background(DroppyUI.window)
            .environment(\.colorScheme, .dark)
    }

    private func render<V: View>(_ view: V, width: CGFloat, height: CGFloat) throws {
        let window = try hostOffscreen(view, width: width, height: height)
        window.contentView = NSView()
        window.close()
    }

    private func renderPNG<V: View>(_ view: V, width: CGFloat, height: CGFloat) throws -> Data {
        let window = try hostOffscreen(view, width: width, height: height)
        defer {
            window.contentView = NSView()
            window.close()
        }
        let host = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func render<V: View>(_ view: V, width: CGFloat, height: CGFloat, to url: URL) throws {
        let png = try renderPNG(view, width: width, height: height)
        try png.write(to: url, options: .atomic)
    }

    private func hostOffscreen<V: View>(_ view: V, width: CGFloat, height: CGFloat) throws -> NSWindow {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: CGSize(width: width, height: height))
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: width, height: height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0..<4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        return window
    }

    private func sourceFile(_ relative: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try String(contentsOf: candidate, encoding: .utf8)
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTFail("missing \(relative)", file: file, line: line)
        return ""
    }
}

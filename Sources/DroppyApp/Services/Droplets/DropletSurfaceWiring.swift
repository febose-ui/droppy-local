import AppKit
import Foundation

// MARK: - Timer pill mirror

/// The live countdown the closed pill shows while the Timer droplet runs.
/// `TimerDropletService.onTick` feeds it; keeping the state separate means the
/// pill redraws for this and nothing else in the droplet.
@MainActor
final class TimerPillMirror: ObservableObject {
    static let shared = TimerPillMirror()

    @Published private(set) var text = ""
    @Published private(set) var isRunning = false
    @Published private(set) var phaseLabel = ""

    func update(text: String, isRunning: Bool, phaseLabel: String) {
        self.text = text
        self.isRunning = isRunning
        self.phaseLabel = phaseLabel
    }
}

// MARK: - Surface copy

/// Short, honest strings shown on the notch for droplet events. Kept pure so
/// the wording is covered by tests without firing a real reminder.
enum DropletSurfaceCopy {
    static func phaseComplete(finished: TimerPhase, next: TimerPhase) -> String {
        L10n.f("%@ finished · next: %@", finished.label, next.label)
    }

    static var breatherTitle: String { L10n.s("Time for a break") }
    static var breatherDetail: String { L10n.s("Rest your eyes and stretch.") }

    static var newestClipCopied: String { L10n.s("Newest clip copied") }
    static var clipboardEmpty: String { L10n.s("Clipboard is empty") }
    static func nothingBound(to title: String) -> String {
        L10n.f("Nothing runs for “%@” yet", title)
    }
}

// MARK: - Ring actions

/// What choosing a Ring entry actually does. Known ids open a real island
/// page or replay the newest clip; anything else gets an honest "nothing is
/// bound here" notice rather than a dead tap.
///
/// `perform` touches `ClipboardService` and `LiveActivityCenter`, both
/// `@MainActor`, so it runs on the main actor (the ring's `onSelect` already
/// fires there). The id mapping stays pure for tests.
enum DropletRingAction {
    /// Island page opened by this action, when it is a page opener. Values are
    /// `NotchHUDView.Tab` raw values.
    static func tabName(for action: RingAction) -> String? {
        switch action.id {
        case "notes": "notes"
        case "clips": "clipboard"
        case "schedule": "today"
        default: nil
        }
    }

    /// "copy" re-copies the newest clip — a real action, not a page.
    static func isCopyAction(_ action: RingAction) -> Bool { action.id == "copy" }

    @MainActor
    static func perform(_ action: RingAction) {
        if let tab = tabName(for: action) {
            NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": tab])
            return
        }
        if isCopyAction(action) {
            if let latest = ClipboardService.shared.items.first {
                guard ClipboardService.shared.copyToClipboard(latest) else {
                    LiveActivityCenter.shared.announce(L10n.s("A file is missing. Check its location in Finder."),
                                                       symbol: "doc.badge.ellipsis", tint: "#FF9F0A")
                    return
                }
                LiveActivityCenter.shared.announce(DropletSurfaceCopy.newestClipCopied, symbol: "doc.on.doc", tint: "#6E8BF2")
            } else {
                LiveActivityCenter.shared.announce(DropletSurfaceCopy.clipboardEmpty, symbol: "doc.on.doc", tint: "#FBBF24")
            }
            return
        }
        LiveActivityCenter.shared.announce(DropletSurfaceCopy.nothingBound(to: L10n.s(action.title)),
                                           symbol: "questionmark.circle", tint: "#FBBF24")
    }
}

// MARK: - Wiring

/// Connects droplet service callbacks to the surfaces that consume them: the
/// pill countdown, the phase-finished Live Activity, the breather reminder
/// and the Ring's selection handler. Called once from `DropletRegistry` so a
/// review/test run that never starts the registry pays nothing.
@MainActor
enum DropletSurfaceWiring {
    /// Live Activities keys the owner can later switch in Settings. Not in
    /// `LiveActivityKeys` (that file is outside this lane); the naming matches
    /// its `settings.live.<key>` convention.
    static let timerActivityKey = "timerPhase"
    static let breatherActivityKey = "breather"

    private static var installed = false
    private static var defaultsObserver: NSObjectProtocol?

    static func install() {
        guard !installed else { return }
        installed = true

        attach(timer: TimerDropletService.shared, mirror: TimerPillMirror.shared)

        TimerDropletService.shared.onPhaseComplete = { finished in
            onMain {
                let service = TimerDropletService.shared
                LiveActivityCenter.shared.post(
                    timerActivityKey, symbol: "timer", tint: "#FBBF24",
                    title: DropletSurfaceCopy.phaseComplete(finished: finished, next: service.phase),
                    detail: TimerDropletLogic.format(service.remaining),
                    duration: 4)
            }
        }

        BreatherService.shared.onReminder = {
            onMain {
                LiveActivityCenter.shared.post(
                    breatherActivityKey, symbol: "leaf.fill", tint: "#34D399",
                    title: DropletSurfaceCopy.breatherTitle,
                    detail: DropletSurfaceCopy.breatherDetail,
                    duration: 8)
            }
        }

        ActionRingService.shared.onSelect = { action in
            onMain { DropletRingAction.perform(action) }
        }

        // The droplet enable switches live in UserDefaults, so every write
        // re-arms the hot-key triggers. `refresh()` is a no-op while the armed
        // state already matches, so this only costs when a toggle flips.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in refreshTriggers() }
        }
        refreshTriggers()
    }

    static func refreshTriggers() {
        WindowSnapTrigger.shared.refresh()
        ActionRingTrigger.shared.refresh()
        VoiceTranscribeTrigger.shared.refresh()
    }

    /// The service's onTick consumer. Testable in isolation: attach a fresh
    /// service and mirror, drive the service, read the mirror. `onMain` runs
    /// the update synchronously when the tick already fires on the main
    /// thread, so the mirror reflects the service in the same call.
    static func attach(timer service: TimerDropletService, mirror: TimerPillMirror) {
        service.onTick = { [weak service, weak mirror] _ in
            onMain {
                guard let service else { return }
                mirror?.update(
                    text: service.countdownText,
                    isRunning: service.isRunning,
                    phaseLabel: service.phase.label)
            }
        }
    }
}

/// Where droplet hot-key registration is allowed. Review launches stay clean
/// (`AppRuntime.isIsolated`), and the test runner never swallows real chords.
enum DropletTriggerGate {
    static var registrationAllowed: Bool {
        !AppRuntime.isIsolated && NSClassFromString("XCTestCase") == nil
    }
}

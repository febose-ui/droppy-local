import AppKit
import Foundation

/// Pure detection of an *active* call from two public signals only: the list
/// of running app names and on-screen window titles (`WindowList`). No private
/// data, no screen contents, no network, no permissions. A window is required
/// as evidence — a running app alone cannot tell us someone is in a meeting.
enum CallDetector {
    struct Evidence: Equatable, Sendable {
        var processNames: [String] = []
        var windows: [WindowEntry] = []
    }

    private struct Match: Equatable, Sendable {
        let provider: CallProvider
        let title: String
        let target: String
    }

    /// Testable from fixtures. Native app windows win over browser tabs so a
    /// Teams desktop call is not mistaken for a lingering browser tab title.
    static func detect(_ evidence: Evidence, now: Date = Date()) -> CallSession? {
        let matches = evidence.windows.compactMap { window -> (owner: String, match: Match)? in
            guard let classified = classify(window: window) else { return nil }
            let match = Match(provider: classified.provider, title: classified.title, target: classified.target)
            return (window.owner.lowercased(), match)
        }
        guard let chosen = matches.first(where: { !isBrowser($0.owner) }) ?? matches.first else { return nil }
        let match = chosen.match
        let capabilities = CallControlMap.capabilities(for: match.provider)
        return CallSession(
            provider: match.provider,
            title: match.title,
            targetProcess: target(for: match, evidence: evidence),
            startedAt: now,
            capabilities: capabilities
        )
    }

    /// The provider and human title for one public window, or nil. Browser
    /// titles are the only place a web meeting appears; we match the host or
    /// the product words Droppy already recognises in `MeetingLinks`.
    static func classify(window: WindowEntry) -> (provider: CallProvider, title: String, target: String)? {
        let owner = window.owner.lowercased()
        let title = window.title.lowercased()
        let raw = window.title.trimmingCharacters(in: .whitespacesAndNewlines)

        if owner.contains("zoom") {
            return (.zoom, genericTitle(raw, fallback: "Zoom Meeting"), window.owner)
        }
        if owner.contains("microsoft teams") || owner == "teams" {
            return (.teams, genericTitle(raw, fallback: "Microsoft Teams Meeting"), window.owner)
        }
        if isBrowser(owner) {
            if title.contains("meet.google.com") || title.contains("google meet") {
                return (.googleMeet, displayTitle(raw), window.owner)
            }
            if title.contains("teams.live.com") || title.contains("microsoft teams") {
                return (.teams, displayTitle(raw), window.owner)
            }
        }
        return nil
    }

    private static func isBrowser(_ owner: String) -> Bool {
        let browsers = ["chrome", "safari", "edge", "firefox", "arc", "brave", "opera", "chromium"]
        return browsers.contains { owner.contains($0) }
    }

    /// A native app's own name ("Zoom", "Microsoft Teams") is not a meeting
    /// title; keep it honest with a generic label instead.
    private static func genericTitle(_ raw: String, fallback: String) -> String {
        let lowered = raw.lowercased()
        if raw.isEmpty || lowered == "zoom" || lowered == "zoom.us"
            || lowered == "microsoft teams" || lowered == "teams" {
            return fallback
        }
        return raw
    }

    /// Drops the trailing browser name so the card shows the meeting, not the
    /// app that happens to host it.
    private static func displayTitle(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - Google Chrome", " - Safari", " - Microsoft Edge", " - Firefox", " - Arc", " - Brave Browser"] {
            if title.hasSuffix(suffix) {
                title = String(title.dropLast(suffix.count))
                break
            }
        }
        return title.isEmpty ? "Meeting" : title
    }

    /// A native app's running process name is a better AppleScript target than
    /// a window owner, which can be localised.
    private static func target(for match: Match, evidence: Evidence) -> String {
        switch match.provider {
        case .zoom:
            return evidence.processNames.first { $0.lowercased().contains("zoom") } ?? match.target
        case .teams:
            return evidence.processNames.first { $0.lowercased().contains("teams") } ?? match.target
        default:
            return match.target
        }
    }

    // MARK: Live sample

    /// Collects the public signals off the main actor and returns a session.
    /// NSWorkspace is read on the main actor because AppKit requires it; all
    /// classification still happens on the caller's background executor.
    static func sample() async -> CallSession? {
        let windows = WindowList.onScreen()
        let names = await MainActor.run {
            NSWorkspace.shared.runningApplications.compactMap { $0.localizedName ?? $0.bundleIdentifier }
        }
        return detect(Evidence(processNames: names, windows: windows))
    }
}

/// Watches for an active call and publishes it. Self-contained so the lead can
/// call `CallMonitor.shared.start()`/`stop()` from AppDelegate without this
/// module owning the app lifecycle. Nothing here asks for a permission and
/// nothing here can send a control — that needs a click on `CallCard`.
@MainActor
final class CallMonitor: ObservableObject {
    static let shared = CallMonitor()

    @Published private(set) var currentCall: CallSession?

    typealias Sampler = @Sendable () async -> CallSession?

    private let sampler: Sampler
    private var task: Task<Void, Never>?

    init(sampler: @escaping Sampler = { await CallDetector.sample() }) {
        self.sampler = sampler
    }

    func start(interval: TimeInterval = 3) {
        guard task == nil, !AppRuntime.isIsolated else { return }
        let sampler = self.sampler
        task = Task { [weak self] in
            while !Task.isCancelled {
                if self == nil { return }
                let session = await sampler()
                guard !Task.isCancelled else { return }
                self?.publish(session)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        publish(nil)
    }

    private func publish(_ session: CallSession?) {
        guard currentCall != session else { return }
        currentCall = session
        let info: [AnyHashable: Any]? = session.map { [CallEvents.sessionKey: $0] }
        NotificationCenter.default.post(name: CallEvents.statusChanged, object: nil, userInfo: info)
    }
}

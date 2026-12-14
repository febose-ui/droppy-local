import Darwin
import Foundation

/// Publishes the running agents. Reading happens on `AgentActivityReader`, off
/// the UI. One loop polls for the whole app: quickly while the Agents page is
/// open or something is working, and less and less often when nothing is.
@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()

    @Published var sessions: [AgentSession] = []
    /// False only until the first reader pass lands, so the page can say it is
    /// scanning instead of flashing an empty state and then replacing it.
    @Published var hasCompletedInitialScan = false
    /// Changes only when the count or the lead task does, so the pill and
    /// menu bar don't redraw on every poll.
    @Published var summary: AgentSummary?

    /// Set by the Agents page while it is on screen.
    var isPageVisible = false {
        didSet { if isPageVisible, !oldValue { pollNow() } }
    }

    let defaults: UserDefaults
    var enabledTools: Set<AgentSession.Tool>
    let reader: AgentActivityReader
    var previewMode = false
    var loop: Task<Void, Never>?
    var pause: Task<Void, Never>?
    var quietPolls = 0
    var announcer = AgentAnnouncer()
    var hasLoaded = false

    init(reader: AgentActivityReader = AgentActivityReader(), defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        self.enabledTools = AgentVisibility.enabled(in: defaults)
        self.reader = reader
    }

    func refresh() async {
        guard !previewMode else { return }
        let latest = await reader.sessions(now: Date(), pageVisible: isPageVisible, tools: enabledTools)
        guard !Task.isCancelled else { return }
        apply(latest)
    }

    /// Takes a fresh reading, and says so on the pill when an agent finishes.
    func apply(_ incoming: [AgentSession], announce: Bool = true) {
        let latest = incoming.filter { enabledTools.contains($0.tool) }
        let finished = hasLoaded ? Self.finished(from: sessions, to: latest) : []
        // Every waiting session, not only the ones that just started waiting:
        // when two start waiting in one poll, the second gets its turn on the
        // next poll. The announcer's per-agent clock keeps repeats off the pill.
        let waiting = latest.filter { $0.waitingFor != nil }
        if !hasLoaded { announcer.markWaiting(waiting, now: Date()) }
        hasLoaded = true
        if !hasCompletedInitialScan { hasCompletedInitialScan = true }
        if latest != sessions { sessions = latest }
        let newSummary = AgentSummary(latest)
        if newSummary != summary { summary = newSummary }
        quietPolls = latest.isEmpty ? quietPolls + 1 : 0
        guard announce else { return }
        // Needing you outranks finishing; either reads for three seconds with
        // the agent's own icon ("Claude needs you", "Codex done"). The
        // announcer keeps short runs and flapping states off the pill.
        switch announcer.next(finished: finished, waiting: waiting, now: Date()) {
        case .needsYou(let asking):
            let tool = asking.via ?? asking.tool
            LiveActivityCenter.shared.post(
                "agents", symbol: "hand.raised.fill", tint: "#FF9F0A",
                title: "\(AgentNames.short(tool.rawValue)) needs you", detail: asking.project, tool: tool.rawValue, duration: 3
            )
        case .done(let done, let others):
            let tool = done.via ?? done.tool
            let name = AgentNames.short(tool.rawValue)
            LiveActivityCenter.shared.post(
                "agents", symbol: "checkmark.circle.fill", tint: "#34D399",
                title: others == 0 ? "\(name) done" : "\(name) + \(others) done", detail: done.project, tool: tool.rawValue, duration: 3
            )
        case nil:
            break
        }
    }

    /// Sessions that were working and have now stopped, or gone.
    static func finished(from old: [AgentSession], to new: [AgentSession]) -> [AgentSession] {
        let stillWorking = Set(new.filter(\.isWorking).map(\.id))
        return old.filter { $0.isWorking && !stillWorking.contains($0.id) }
    }

    /// Seconds until the next reading. Nothing running backs off to a minute.
    static func pollInterval(working: Int, idle: Int, pageVisible: Bool, quietPolls: Int) -> TimeInterval {
        if pageVisible { return 3 }
        if working > 0 { return 10 }
        if idle > 0 { return 30 }
        return min(60, 20 + 10 * Double(max(0, quietPolls - 1)))
    }

    func startBackgroundPolling() {
        guard loop == nil, !previewMode, !enabledTools.isEmpty else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let working = self.sessions.filter(\.isWorking).count
                let delay = Self.pollInterval(
                    working: working, idle: self.sessions.count - working,
                    pageVisible: self.isPageVisible, quietPolls: self.quietPolls
                )
                let pause = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
                self.pause = pause
                _ = await pause.value
            }
        }
    }

    func settingsChanged() {
        let next = AgentVisibility.enabled(in: defaults)
        guard next != enabledTools, !previewMode else { return }
        enabledTools = next
        apply(sessions, announce: false)
        if next.isEmpty { stopBackgroundPolling() }
        else if loop == nil { startBackgroundPolling() }
        else { pollNow() }
    }

    func stopBackgroundPolling() {
        loop?.cancel()
        pause?.cancel()
        loop = nil
    }

    /// Cuts the current wait short, for when the page opens.
    func pollNow() {
        pause?.cancel()
        if loop == nil { Task { await refresh() } }
    }

    func seedForPreview(_ items: [AgentSession]) {
        previewMode = true
        sessions = items
        summary = AgentSummary(items)
        hasCompletedInitialScan = true
    }
}

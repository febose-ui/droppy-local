import SwiftUI

/// The states an agent row can be in, most urgent first.
enum AgentDisplayState: Int, Comparable, CaseIterable, Sendable {
    case waiting, errored, stuck, running, done, observing

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .waiting: "Waiting"
        case .errored: "Errored"
        case .stuck: "Stuck"
        case .running: "Running"
        case .done: "Done"
        case .observing: "Observing"
        }
    }

    var tint: Color {
        switch self {
        case .waiting: DroppyUI.amber
        case .errored: DroppyUI.danger
        case .stuck: DroppyUI.agentStuck
        // Working is a soft sky that breathes; green is kept for Done.
        case .running: DroppyUI.activity
        case .done: DroppyUI.success
        case .observing: Color.white.opacity(0.42)
        }
    }

    /// Whether its orb breathes.
    var isLive: Bool { self == .waiting || self == .running }
}

/// One row on the Agents page: what the file readers saw, joined with what the
/// hook reported for the same session.
struct AgentRowModel: Identifiable, Equatable {
    let id: String
    let title: String
    let project: String
    let toolName: String
    let state: AgentDisplayState
    /// "editing checkout.ts", or nil.
    let detail: String?
    /// When the current state began.
    let since: Date
    /// The hook's session id, when the hook has spoken for it.
    let hookID: String?
    let canSteer: Bool
    let monitor: AgentSession?
    /// The agent behind a host app (T3 running Claude): its icon leads the row.
    var viaName: String? = nil
    /// The newest thing the hook saw it do ("Ran npm test"), when hooked.
    var lastLine: String? = nil
    /// Files it has edited this session, when hooked.
    var filesEdited = 0

    /// T3's scratch threads have no folder of their own; T3 files them under
    /// a project called "No project" in `~/.t3/scratch`.
    var hasRealProject: Bool {
        let scratch = monitor?.repoPath.map { $0.hasSuffix("/.t3/scratch") } ?? false
        return !scratch && project != "No project" && !project.isEmpty
    }

    /// A stand-in task a reader writes when it knows nothing but the folder:
    /// "Working in shop", "Observing in shop".
    var hasRealTitle: Bool {
        let text = title.trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && text != "Working in \(project)" && text != "Observing in \(project)"
    }

    /// The row's first line: the project, or the work itself when there's no
    /// real project ("Optimise battery", not "No project").
    var headline: String {
        hasRealProject || !hasRealTitle ? project : title
    }

    /// The row's third line: the newest step, else the task, else (when the
    /// task would only repeat the headline) which tool and for how long.
    func caption(now: Date) -> String {
        if let lastLine, !lastLine.isEmpty { return lastLine }
        if hasRealTitle && headline != title { return title }
        let open = monitor.map { now.timeIntervalSince($0.startedAt) }
        return open.map { "\(toolName) \u{00B7} open \(agentDuration($0, showsSeconds: false))" } ?? toolName
    }

    /// "RUNNING · EDITING CHECKOUT.TS": what the row's second line shows.
    var statusLine: String {
        ([state.label] + (detail.map { [$0] } ?? [])).joined(separator: " \u{00B7} ")
    }

    var stateLine: String {
        ([state.label] + (detail.map { [$0] } ?? []) + [toolName, project]).joined(separator: " \u{00B7} ")
    }
}

enum AgentBoard {
    /// A finished session reads as Done this long, then as Observing.
    static let doneWindow: TimeInterval = 15 * 60
    /// A hook-only session with no event for this long is no longer running.
    static let hookQuiet: TimeInterval = 120
    /// Still marked working, but its hook has said nothing for this long.
    static let stuckAfter: TimeInterval = 10 * 60

    static func rows(sessions: [AgentSession], hook: [String: HookSession], pending: [PendingApproval], now: Date) -> [AgentRowModel] {
        guard !sessions.isEmpty || !hook.isEmpty else { return [] }
        var hookByKey: [String: HookSession] = [:]
        hookByKey.reserveCapacity(hook.count)
        for session in hook.values { hookByKey[session.id.lowercased()] = session }
        var waitingSince: [String: Date] = [:]
        if !pending.isEmpty {
            waitingSince.reserveCapacity(pending.count)
            for approval in pending {
                let key = approval.request.agentId.lowercased()
                if let existing = waitingSince[key] {
                    if approval.receivedAt < existing { waitingSince[key] = approval.receivedAt }
                } else {
                    waitingSince[key] = approval.receivedAt
                }
            }
        }
        var used = Set<String>()
        used.reserveCapacity(hook.count)
        var rows: [AgentRowModel] = []
        rows.reserveCapacity(sessions.count + hook.count)

        for session in sessions {
            let key = session.nativeSessionID?.lowercased()
            let hooked = key.flatMap { hookByKey[$0] }
            if let key, hooked != nil { used.insert(key) }
            let waiting = key.flatMap { waitingSince[$0] }
            let state: AgentDisplayState
            if waiting != nil || session.waitingFor != nil { state = .waiting }
            else if session.failed || hooked?.state == .errored { state = .errored }
            else if session.isWorking, !session.isRunningCommand, let hooked, now.timeIntervalSince(hooked.lastEventAt) >= stuckAfter { state = .stuck }
            else if session.isWorking, !session.isRunningCommand, let last = session.lastActivityAt, now.timeIntervalSince(last) >= stuckAfter { state = .stuck }
            else if session.isWorking { state = .running }
            else if now.timeIntervalSince(session.statusSince) < doneWindow { state = .done }
            else { state = .observing }
            let monitorLine: String? = state == .running
                ? (session.recentSteps.last?.text ?? session.lastReply)
                : (session.lastReply ?? session.recentSteps.last?.text)
            rows.append(AgentRowModel(
                id: session.id,
                title: hooked?.task ?? session.task,
                project: session.project,
                toolName: session.tool.rawValue,
                state: state,
                detail: detail(state, hooked: hooked, session: session, now: now),
                since: waiting ?? session.statusSince,
                hookID: hooked?.id,
                canSteer: hooked?.kind.canSteer ?? false,
                monitor: session,
                viaName: session.via?.rawValue,
                lastLine: hooked?.steps.last?.text ?? monitorLine,
                filesEdited: hooked?.editedFiles.count ?? 0
            ))
        }

        for session in hook.values where !used.contains(session.id.lowercased()) {
            let waiting = waitingSince[session.id.lowercased()]
            let quiet = now.timeIntervalSince(session.lastEventAt)
            guard waiting != nil || quiet < doneWindow else { continue }
            let state: AgentDisplayState
            if waiting != nil { state = .waiting }
            else if session.state == .errored { state = .errored }
            else if session.state == .running, quiet < hookQuiet { state = .running }
            else { state = .done }
            rows.append(AgentRowModel(
                id: "hook-\(session.id)",
                title: session.task ?? "Working in \(session.project)",
                project: session.project,
                toolName: session.kind.shortName,
                state: state,
                detail: state == .waiting ? "needs approval" : state == .running ? session.activity : nil,
                since: waiting ?? (state == .running ? session.startedAt : session.lastEventAt),
                hookID: session.id,
                canSteer: session.kind.canSteer,
                monitor: nil,
                lastLine: session.steps.last?.text,
                filesEdited: session.editedFiles.count
            ))
        }

        return rows.sorted {
            if $0.state != $1.state { return $0.state < $1.state }
            if $0.since != $1.since { return $0.since > $1.since }
            return $0.id < $1.id
        }
    }

    /// A hook's pending approval is ours to answer; otherwise the host's own words.
    private static func waitingDetail(hooked: HookSession?, session: AgentSession) -> String {
        hooked == nil ? (session.waitingFor ?? "needs approval") : "needs approval"
    }

    private static func detail(_ state: AgentDisplayState, hooked: HookSession?, session: AgentSession, now: Date) -> String? {
        switch state {
        case .waiting: return waitingDetail(hooked: hooked, session: session)
        case .running: return hooked?.activity ?? session.activity.map(lowercasedFirst)
        case .stuck:
            // `rows` marks a session stuck when *either* heartbeat is old. The
            // detail must quote that old heartbeat, not the other one: a T3 run
            // that went quiet while its hook still pings used to read
            // "Stuck · quiet for 1m", which contradicts the state.
            let quiet = [hooked.map({ now.timeIntervalSince($0.lastEventAt) }),
                         session.lastActivityAt.map({ now.timeIntervalSince($0) })]
                .compactMap { $0 }.max() ?? 0
            return "quiet for \(islandTimeLeft(quiet))"
        case .done where session.stopped: return "stopped"
        default: return nil
        }
    }

    /// The header's orb follows the most urgent row.
    static func mood(_ rows: [AgentRowModel]) -> AgentDisplayState {
        rows.map(\.state).min() ?? .observing
    }

    private static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

/// "Claude", "Codex", "T3": the name the pill and announcements use.
enum AgentNames {
    static func short(_ tool: String) -> String {
        for suffix in [" Code", " CLI", " Agent", " Bot"] where tool.hasSuffix(suffix) {
            return String(tool.dropLast(suffix.count))
        }
        return tool
    }
}

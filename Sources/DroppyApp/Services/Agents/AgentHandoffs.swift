import Foundation

/// One session handed to another agent.
struct AgentHandoff: Codable, Equatable, Identifiable, Sendable {
    let id: String
    /// The source session: its native id, else the hook's id, lowercased.
    let fromKey: String
    let fromTool: String
    let launch: AgentLaunch
    let task: String
}

/// Hand to…: the task text for the next agent, and the links between the two
/// sessions, kept on this Mac (`agents.handoffs.v1`).
@MainActor
final class AgentHandoffs: ObservableObject {
    static let shared = AgentHandoffs()
    static let key = "agents.handoffs.v1"

    @Published private(set) var records: [AgentHandoff]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        records = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([AgentHandoff].self, from: $0) } ?? []
    }

    func add(_ handoff: AgentHandoff) {
        records = Array((records + [handoff]).suffix(200))
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.key) }
    }

    /// The key a session is linked by.
    static func key(for row: AgentRowModel) -> String? {
        (row.monitor?.nativeSessionID ?? row.hookID)?.lowercased()
    }

    /// Links for a session: hand-offs it made, and the one that started it.
    func links(for key: String?, rows: [AgentRowModel], sessions: [AgentSession]) -> [AgentSessionLink] {
        guard let key else { return [] }
        var links: [AgentSessionLink] = records.filter { $0.fromKey == key }.map { record in
            let target = Self.session(for: record.launch, in: sessions)
            return AgentSessionLink(id: record.id, direction: .to, tool: record.launch.tool, task: Self.firstLine(record.task),
                                    rowID: target.flatMap { session in rows.first { $0.monitor?.id == session.id }?.id })
        }
        let mine = rows.first { Self.key(for: $0) == key }?.monitor
        for record in records where mine.map({ Self.session(for: record.launch, in: [$0]) != nil }) == true {
            links.append(AgentSessionLink(id: record.id + "-from", direction: .from, tool: record.fromTool, task: Self.firstLine(record.task),
                                          rowID: rows.first { Self.key(for: $0) == record.fromKey }?.id))
        }
        return links
    }

    /// The session a launch became: Claude by its session id, others by
    /// folder, the first one there that started after the launch.
    static func session(for launch: AgentLaunch, in sessions: [AgentSession]) -> AgentSession? {
        guard let tool = AgentSession.Tool(rawValue: launch.tool) else { return nil }
        if let id = launch.sessionID?.lowercased() {
            return sessions.first { $0.tool == tool && $0.nativeSessionID?.lowercased() == id }
        }
        let folder = URL(fileURLWithPath: launch.folder).standardizedFileURL.path
        return sessions
            .filter { $0.tool == tool && $0.repoPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == folder
                && $0.startedAt >= launch.launchedAt.addingTimeInterval(-60) }
            .min { $0.startedAt < $1.startedAt }
    }

    static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? text
    }

    // MARK: The task for the next agent

    /// "Picking up from Codex in shop." with the task, what it did and the
    /// files it changed, ready to edit before starting.
    static func task(fromTool: String, project: String, task: String, steps: [ReplayStep], changedFiles: [String]) -> String {
        var parts = ["Picking up from \(fromTool) in \(project).", "Task: \(task)"]
        let done = steps.filter { ![.allowed, .alwaysAllowed, .autoAllowed].contains($0.kind) && !$0.text.hasPrefix("Checkpoint saved") }
            .suffix(8).map { "- \($0.text)" }
        if !done.isEmpty { parts.append("What it did so far:\n" + done.joined(separator: "\n")) }
        if !changedFiles.isEmpty {
            parts.append("Files it changed:\n" + changedFiles.prefix(20).map { "- \($0)" }.joined(separator: "\n")
                         + (changedFiles.count > 20 ? "\n- and \(changedFiles.count - 20) more" : ""))
        }
        parts.append("Review what's there and carry on from where it stopped.")
        return SecretRedactor.redact(parts.joined(separator: "\n\n"))
    }

    /// Changed files relative to the repo: the hook's list, else git status.
    static func changedFiles(repo: String?, edited: Set<String>) -> [String] {
        guard let repo else { return edited.sorted() }
        let top = AgentGit.topLevel(repo) ?? repo
        if !edited.isEmpty {
            return edited.map { $0.hasPrefix(top + "/") ? String($0.dropFirst(top.count + 1)) : $0 }.sorted()
        }
        let status = AgentGit.run(["status", "--porcelain", "--untracked-files=all"], in: top)
        guard status.ok else { return [] }
        return status.output.split(separator: "\n").compactMap { line in
            guard line.count > 3 else { return nil }
            let name = String(line.dropFirst(3))
            return name.range(of: " -> ").map { String(name[$0.upperBound...]) } ?? name
        }
    }
}

import AppKit
import Foundation

/// Handing a note to a coding agent: which agents can take one, the task text,
/// the Terminal script that starts the agent, and how the note finds the
/// session it started.
enum NoteHandoffs {
    /// The agents a note can go to, in menu order.
    static let tools: [AgentSession.Tool] = [.claude, .codex, .opencode]

    static func binary(for tool: AgentSession.Tool) -> String? {
        switch tool {
        case .claude: "claude"
        case .codex: "codex"
        case .opencode: "opencode"
        default: nil
        }
    }

    /// Where the CLIs install themselves; the app doesn't get the shell's PATH.
    static func cliPath(for tool: AgentSession.Tool, home: URL = AppRuntime.home,
                        exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        guard let name = binary(for: tool) else { return nil }
        let folders = [".local/bin", ".opencode/bin", ".claude/local", ".bun/bin", ".npm-global/bin", ".volta/bin"].map { home.appendingPathComponent($0).path }
            + ["/opt/homebrew/bin", "/usr/local/bin"]
        return folders.map { "\($0)/\(name)" }.first(where: exists)
    }

    /// The note as a task: title, body, and the checklist as Markdown boxes.
    static func task(for note: IslandNote) -> String {
        var parts = [note.text]
        let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { parts.append(body) }
        if !note.checklist.isEmpty {
            parts.append(note.checklist.map { "- [\($0.done ? "x" : " ")] \($0.text)" }.joined(separator: "\n"))
        }
        let links = note.attachments.compactMap { $0.kind == .link ? $0.url?.absoluteString : ($0.kind == .file ? $0.resolvedFileURL()?.path : nil) }
        if !links.isEmpty { parts.append("Attached:\n" + links.map { "- \($0)" }.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    static func arguments(for tool: AgentSession.Tool, task: String, sessionID: String?) -> [String] {
        switch tool {
        case .claude: (sessionID.map { ["--session-id", $0] } ?? []) + [task]
        case .opencode: ["--prompt", task]
        default: [task]
        }
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A one-shot Terminal script: it deletes itself, moves to the folder and
    /// starts the agent there with the task.
    static func script(cli: String, arguments: [String], folder: String) -> String {
        """
        #!/bin/zsh -l
        rm -f -- "$0"
        cd -- \(shellQuote(folder)) || { echo "Droppy: can't open \(folder.replacingOccurrences(of: "\"", with: ""))"; exit 1; }
        exec \(([cli] + arguments).map(shellQuote).joined(separator: " "))

        """
    }

    enum StartError: Error, Equatable { case notInstalled, folderMissing, couldNotWrite, terminalFailed }

    /// Writes the script under ~/.notchagent/handoff (0700) and opens it in Terminal.
    @MainActor
    static func start(_ note: IslandNote, tool: AgentSession.Tool, folder: URL, now: Date = Date()) -> Result<NoteHandoff, StartError> {
        guard let cli = cliPath(for: tool) else { return .failure(.notInstalled) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return .failure(.folderMissing) }
        let sessionID = tool == .claude ? UUID().uuidString.lowercased() : nil
        let text = script(cli: cli, arguments: arguments(for: tool, task: task(for: note), sessionID: sessionID), folder: folder.path)
        let directory = AppRuntime.home.appendingPathComponent(".notchagent/handoff", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("\(UUID().uuidString).command")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o700]) else {
            return .failure(.couldNotWrite)
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { try? FileManager.default.removeItem(at: file) }
        }
        return .success(NoteHandoff(tool: tool.rawValue, folder: folder.path, launchedAt: now, sessionID: sessionID))
    }

    // MARK: Following the session

    enum Status: Equatable {
        case starting
        case running(String?)
        case waiting(String)
        case finished
        /// Started, but its session isn't visible (that agent's reading is off, or it never began).
        case unknown
    }

    /// Claude by the session id it was given; Codex and OpenCode by folder, the
    /// first session there that began after the hand-off.
    static func session(for handoff: NoteHandoff, in sessions: [AgentSession]) -> AgentSession? {
        guard let tool = AgentSession.Tool(rawValue: handoff.tool) else { return nil }
        if let id = handoff.sessionID?.lowercased() {
            return sessions.first { $0.tool == tool && $0.nativeSessionID?.lowercased() == id }
        }
        let folder = URL(fileURLWithPath: handoff.folder).standardizedFileURL.path
        return sessions
            .filter { $0.tool == tool && $0.repoPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == folder
                && $0.startedAt >= handoff.launchedAt.addingTimeInterval(-60) }
            .min { $0.startedAt < $1.startedAt }
    }

    static let startGrace: TimeInterval = 180

    static func status(_ handoff: NoteHandoff, session: AgentSession?, now: Date) -> Status {
        if let session {
            if let waiting = session.waitingFor { return .waiting(waiting) }
            if session.isWorking { return .running(session.activity) }
            // Idle straight after launch is the agent still starting.
            return now.timeIntervalSince(handoff.launchedAt) < 20 ? .starting : .finished
        }
        if handoff.finishedAt != nil { return .finished }
        return now.timeIntervalSince(handoff.launchedAt) < startGrace ? .starting : .unknown
    }

    static func label(_ status: Status, tool: String) -> String {
        switch status {
        case .starting: "\(tool) \u{00B7} starting"
        case .running(let activity): "\(tool) \u{00B7} " + (activity.map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? "working")
        case .waiting(let what): "\(tool) \u{00B7} \(what)"
        case .finished: "\(tool) \u{00B7} finished"
        case .unknown: "\(tool) \u{00B7} started in Terminal"
        }
    }
}

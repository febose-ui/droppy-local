import Darwin
import Foundation

/// One coding agent on this Mac, as its own records describe it.
struct AgentSession: Identifiable, Equatable, Sendable {
    enum Tool: String, Sendable {
        case claude = "Claude"
        case codex = "Codex"
    }

    let id: String
    let tool: Tool
    let project: String
    /// The latest thing it was asked to do.
    let task: String
    /// What it's doing this moment. Only known while working.
    let activity: String?
    let isWorking: Bool
    let startedAt: Date
    /// When it last started working, or last went idle.
    let statusSince: Date
}

/// Publishes the running agents. Reading happens on `AgentActivityReader`, off the UI.
@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()

    @Published private(set) var sessions: [AgentSession] = []

    private let reader = AgentActivityReader()
    private var previewMode = false

    func refresh() async {
        guard !previewMode else { return }
        let latest = await reader.sessions(now: Date())
        if latest != sessions { sessions = latest }
    }

    func seedForPreview(_ items: [AgentSession]) {
        previewMode = true
        sessions = items
    }
}

/// Reads what Claude Code and Codex record about their sessions. Read-only.
actor AgentActivityReader {
    /// A Codex session has no process record, so one counts as around until
    /// its log has been quiet this long.
    private static let codexQuietLimit: TimeInterval = 15 * 60
    private static let tailBytes = 2_000_000
    private static let longestLine = 512_000

    private struct Digest {
        var task: String?
        var activity: String?
        var isWorking = false
        var statusSince: Date?
        var startedAt: Date?
        var project: String?
    }

    private struct ClaudeRecord: Decodable {
        let pid: Int32
        let sessionId: String
        let cwd: String
        let startedAt: Double
        let status: String?
        let statusUpdatedAt: Double?
        let name: String?
    }

    private let home: URL
    private let isAlive: @Sendable (Int32) -> Bool
    private var cache: [URL: (modified: Date, digest: Digest)] = [:]

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isAlive: @escaping @Sendable (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    ) {
        self.home = home
        self.isAlive = isAlive
    }

    /// Working first, then whichever changed most recently.
    func sessions(now: Date) -> [AgentSession] {
        (claudeSessions() + codexSessions(now: now)).sorted {
            if $0.isWorking != $1.isWorking { return $0.isWorking }
            if $0.statusSince != $1.statusSince { return $0.statusSince > $1.statusSince }
            return $0.id < $1.id
        }
    }

    // MARK: Claude Code

    private func claudeSessions() -> [AgentSession] {
        let folder = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { file -> AgentSession? in
                guard let data = try? Data(contentsOf: file),
                      let record = try? JSONDecoder().decode(ClaudeRecord.self, from: data),
                      isAlive(record.pid) else { return nil }

                let folderName = String(record.cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
                let transcript = home.appendingPathComponent(".claude/projects/\(folderName)/\(record.sessionId).jsonl")
                let digest = self.digest(of: transcript, using: Self.readClaudeTail)
                let isWorking = record.status == "busy"
                let startedAt = Date(timeIntervalSince1970: record.startedAt / 1000)

                return AgentSession(
                    id: "claude-\(record.sessionId)",
                    tool: .claude,
                    project: Self.projectName(record.cwd),
                    task: digest.task ?? record.name ?? "Working in \(Self.projectName(record.cwd))",
                    activity: isWorking ? digest.activity : nil,
                    isWorking: isWorking,
                    startedAt: startedAt,
                    statusSince: record.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? startedAt
                )
            }
    }

    private static func readClaudeTail(_ lines: [Data]) -> Digest {
        var digest = Digest()
        for line in lines.reversed() {
            if digest.task != nil, digest.activity != nil { break }
            guard let object = json(line) else { continue }
            switch object["type"] as? String {
            case "last-prompt" where digest.task == nil:
                digest.task = (object["lastPrompt"] as? String).flatMap(cleanPrompt)
            case "assistant" where digest.activity == nil:
                let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                if let use = content.last(where: { $0["type"] as? String == "tool_use" }), let name = use["name"] as? String {
                    digest.activity = describe(tool: name, input: use["input"] as? [String: Any] ?? [:])
                }
            default:
                break
            }
        }
        return digest
    }

    private static func describe(tool: String, input: [String: Any]) -> String {
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash": return (input["description"] as? String) ?? "Running a command"
        case "Edit", "Write", "NotebookEdit": return file.map { "Editing \($0)" } ?? "Editing a file"
        case "Read": return file.map { "Reading \($0)" } ?? "Reading a file"
        case "Grep", "Glob": return "Searching the code"
        case "WebFetch", "WebSearch": return "Looking something up online"
        case "Agent", "Task": return "Running a helper agent"
        default:
            let short = tool.components(separatedBy: "__").last ?? tool
            return "Using \(short.replacingOccurrences(of: "_", with: " "))"
        }
    }

    // MARK: Codex

    private func codexSessions(now: Date) -> [AgentSession] {
        let calendar = Calendar.current
        let days = [now, calendar.date(byAdding: .day, value: -1, to: now) ?? now].map { calendar.dateComponents([.year, .month, .day], from: $0) }
        let folders = days.map { parts in
            home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        }

        return folders.flatMap { folder -> [AgentSession] in
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            return files.compactMap { file -> AgentSession? in
                guard file.pathExtension == "jsonl",
                      let modified = try? file.resourceValues(forKeys: Set(keys)).contentModificationDate,
                      now.timeIntervalSince(modified) < Self.codexQuietLimit else { return nil }

                var digest = self.digest(of: file, using: Self.readCodexTail)
                if digest.project == nil || digest.startedAt == nil { fillCodexHeader(of: file, into: &digest) }
                let project = digest.project ?? "Codex"
                let startedAt = digest.startedAt ?? modified

                return AgentSession(
                    id: "codex-\(file.deletingPathExtension().lastPathComponent)",
                    tool: .codex,
                    project: project,
                    task: digest.task ?? "Working in \(project)",
                    activity: digest.isWorking ? digest.activity : nil,
                    isWorking: digest.isWorking,
                    startedAt: startedAt,
                    statusSince: digest.statusSince ?? modified
                )
            }
        }
    }

    private static func readCodexTail(_ lines: [Data]) -> Digest {
        var digest = Digest()
        var foundStatus = false
        for line in lines.reversed() {
            if foundStatus, digest.task != nil, digest.activity != nil { break }
            guard let object = json(line), let payload = object["payload"] as? [String: Any] else { continue }
            switch (object["type"] as? String, payload["type"] as? String) {
            case ("event_msg", "task_started"?) where !foundStatus:
                foundStatus = true
                digest.isWorking = true
                digest.statusSince = date(object["timestamp"])
            case ("event_msg", "task_complete"?) where !foundStatus, ("event_msg", "turn_aborted"?) where !foundStatus:
                foundStatus = true
                digest.statusSince = date(object["timestamp"])
            case ("response_item", "message"?) where digest.task == nil && payload["role"] as? String == "user":
                let content = payload["content"] as? [[String: Any]] ?? []
                digest.task = content.compactMap { $0["text"] as? String }.compactMap(cleanPrompt).last
            case ("response_item", "custom_tool_call"?) where digest.activity == nil,
                 ("response_item", "function_call"?) where digest.activity == nil:
                digest.activity = describeCodex(tool: payload["name"] as? String ?? "")
            default:
                break
            }
        }
        return digest
    }

    private static func describeCodex(tool: String) -> String {
        if tool.contains("patch") || tool.contains("edit") { return "Editing files" }
        if tool.contains("exec") || tool.contains("shell") { return "Running a command" }
        return tool.isEmpty ? "Working" : "Using \(tool.replacingOccurrences(of: "_", with: " "))"
    }

    /// The first line says where it runs and when it began. It carries the
    /// tool's whole instructions, so it can be long.
    private func fillCodexHeader(of file: URL, into digest: inout Digest) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1_000_000),
              let first = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: true).first,
              let object = try? JSONSerialization.jsonObject(with: Data(first)) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        if let cwd = payload["cwd"] as? String { digest.project = Self.projectName(cwd) }
        digest.startedAt = Self.date(payload["timestamp"]) ?? Self.date(object["timestamp"])
    }

    // MARK: Shared

    /// Parsed only when the file has changed, since a transcript can be tens of megabytes.
    private func digest(of file: URL, using parse: ([Data]) -> Digest) -> Digest {
        guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return Digest()
        }
        if let cached = cache[file], cached.modified == modified { return cached.digest }
        let result = parse(Self.tailLines(of: file))
        cache[file] = (modified, result)
        return result
    }

    private static func tailLines(of file: URL) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true).map { Data($0) }
        // The first line of a partial read starts mid-record.
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    private static func json(_ line: Data) -> [String: Any]? {
        guard line.count <= longestLine else { return nil }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// Drops the tags and attachment notes tools add around what the person typed.
    static func cleanPrompt(_ raw: String) -> String? {
        let cleaned = raw
            .replacingOccurrences(of: #"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\[(Attached image|Image)[^\]]*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func projectName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return url.deletingLastPathComponent().lastPathComponent == "scratch" ? "Scratch" : url.lastPathComponent
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

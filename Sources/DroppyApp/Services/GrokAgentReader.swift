import Foundation

/// The local Grok Bot installation uses Homebrew PostgreSQL and OS-user trust
/// authentication. Never use the application's runtime password or write to it.
enum GrokAgentReader {
    static let query = """
    SELECT COALESCE(json_agg(x), '[]'::json) FROM (
      SELECT r.id, b.id AS bot, b.name, left(t.prompt, 500) AS prompt, r.status,
        extract(epoch FROM r."createdAt")::double precision AS created,
        extract(epoch FROM r."updatedAt")::double precision AS updated
      FROM runs r JOIN bots b ON b.id = r."botId"
      JOIN tasks t ON t.id = r."taskId"
      WHERE b."archivedAt" IS NULL AND
        (r.status IN ('queued','leased','running','waiting_input','waiting_takeover')
         OR r."completedAt" > now() - interval '15 minutes')
      ORDER BY r."updatedAt" DESC LIMIT 60
    ) x;
    """

    static func sessions() -> [AgentSession] {
        let paths = ["/opt/homebrew/bin/psql", "/usr/local/bin/psql"]
        guard let executable = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-X", "-w", "-h", "127.0.0.1", "-p", "5432", "-U", NSUserName(), "-d", "grokbot", "-At", "-c", query]
        // Explicit connection settings ignore inherited PG* variables. Read-only
        // applies before any SQL runs; no migrations or credential prompts.
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": AppRuntime.home.path,
            "PGCONNECT_TIMEOUT": "2", "PGOPTIONS": "-c default_transaction_read_only=on -c statement_timeout=2000 -c lock_timeout=500"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationStatus == 0 else { return [] }
        return decode(data)
    }

    private struct Run: Decodable {
        let id: String
        /// The bot's id; older rows (and tests) may only carry its name.
        let bot: String?
        let name: String
        let prompt: String
        let status: String
        let created: Double
        let updated: Double
    }

    /// One session per bot, not per run: a bot that answers often (a test
    /// harness sending "hello" every few seconds) filled the Agents page
    /// with a row per run. The bot's row follows its most pressing run:
    /// waiting on you, else working, else the latest.
    static func decode(_ data: Data) -> [AgentSession] {
        guard let runs = try? JSONDecoder().decode([Run].self, from: data) else { return [] }
        let working: Set<String> = ["queued", "leased", "running"]
        let waiting: Set<String> = ["waiting_input", "waiting_takeover"]
        let known = working.union(waiting).union(["completed", "failed", "cancelled"])
        var order: [String] = []
        var byBot: [String: [Run]] = [:]
        // Rows arrive newest first, so the first bot seen is the most recent.
        for run in runs where known.contains(run.status) {
            let key = run.bot ?? run.name
            if byBot[key] == nil { order.append(key) }
            byBot[key, default: []].append(run)
        }
        return order.compactMap { key in
            guard let runs = byBot[key],
                  let lead = runs.first(where: { waiting.contains($0.status) })
                    ?? runs.first(where: { working.contains($0.status) })
                    ?? runs.max(by: { $0.updated < $1.updated })
            else { return nil }
            let task = lead.prompt.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let going = runs.filter { working.contains($0.status) }.count
            let waitingFor: String? = switch lead.status {
            case "waiting_input": "Waiting for your answer"
            case "waiting_takeover": "Waiting for computer takeover"
            default: nil
            }
            var session = AgentSession(id: "grok-\(key)", tool: .grok, project: lead.name,
                task: task.isEmpty ? "Grok Bot task" : task,
                activity: waitingFor ?? (going > 1 ? "\(going) runs going" : nil),
                isWorking: working.contains(lead.status), startedAt: Date(timeIntervalSince1970: lead.created),
                statusSince: Date(timeIntervalSince1970: lead.updated))
            // A run waiting on you reads as Waiting, not Done.
            session.waitingFor = waitingFor.map { $0.prefix(1).lowercased() + $0.dropFirst() }
            return session
        }
    }
}

import Foundation

/// The local Grok Bot installation uses Homebrew PostgreSQL and OS-user trust
/// authentication. Never use the application's runtime password or write to it.
enum GrokAgentReader {
    static let query = """
    SELECT COALESCE(json_agg(x), '[]'::json) FROM (
      SELECT r.id, b.name, left(t.prompt, 500) AS prompt, r.status,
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
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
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
        let name: String
        let prompt: String
        let status: String
        let created: Double
        let updated: Double
    }

    static func decode(_ data: Data) -> [AgentSession] {
        guard let runs = try? JSONDecoder().decode([Run].self, from: data) else { return [] }
        let working: Set<String> = ["queued", "leased", "running"]
        let known = working.union(["waiting_input", "waiting_takeover", "completed", "failed", "cancelled"])
        return runs.filter { known.contains($0.status) }.map { run in
            let task = run.prompt.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let activity: String? = switch run.status {
            case "waiting_input": "Waiting for your answer"
            case "waiting_takeover": "Waiting for computer takeover"
            default: nil
            }
            return AgentSession(id: "grok-\(run.id)", tool: .grok, project: run.name,
                task: task.isEmpty ? "Grok Bot task" : task, activity: activity,
                isWorking: working.contains(run.status), startedAt: Date(timeIntervalSince1970: run.created),
                statusSince: Date(timeIntervalSince1970: run.updated))
        }
    }
}

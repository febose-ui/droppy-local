import Foundation

/// Connects Claude Code and Codex to the notch: installs a stable copy of
/// `agent-hook` at `~/.notchagent/bin/agent-hook`, adds Droppy's entries to the
/// agent's hook config (every other hook stays as it is), and takes them out
/// again. Every change backs the file up first as `<file>.bak-droppy-<time>`.
struct AgentHookInstaller {
    enum Agent: String, CaseIterable, Identifiable, Codable, Sendable {
        case claude, codex
        var id: String { rawValue }
        var displayName: String { self == .claude ? "Claude Code" : "Codex" }
    }

    struct Status: Equatable, Sendable {
        /// Every entry Droppy needs is in the agent's config.
        var installed = false
        /// Installed, pointing at the stable hook, and that hook matches this app's copy.
        var current = false
        /// Droppy is listening on its socket.
        var reachable = false
        /// Codex only: trust is recorded for Droppy's entries. Nil for Claude Code.
        var trusted: Bool?
        /// An old entry (for example one pointing into a repo folder) is still there.
        var stale = false

        var isGood: Bool { installed && current && reachable && trusted != false && !stale }

        /// "Connected", "Not connected", "Needs repair: …".
        var summary: String {
            if !installed && !stale { return "Not connected" }
            if stale || !current { return "Needs repair: the hook is out of date" }
            if trusted == false { return "Needs repair: Codex doesn't trust the hook yet" }
            if !reachable { return "Connected, but Droppy isn't listening" }
            return "Connected"
        }
    }

    /// One hook entry Droppy adds.
    struct Entry: Equatable {
        let event: String
        let matcher: String?
        let timeout: Int
    }

    struct Report: Equatable {
        var backup: URL?
        var restoredBackup = false
        var trustRecorded: Bool?
    }

    enum Failure: Error, Equatable {
        case noHookSource
        case unreadableConfig(String)
    }

    let home: URL
    /// The hook this app ships (Contents/Resources/agent-hook), or the repo's in development.
    var hookSource: URL?
    var isListening: () -> Bool = { FileManager.default.fileExists(atPath: AgentIPCServer.defaultPath) }
    /// Records Codex trust for Droppy's entries (through Codex's own app server).
    var recordCodexTrust: (_ hooksFile: URL) -> Bool = { CodexHookTrust.trustDroppyHooks(hooksFile: $0) }
    /// Reads whether Codex trusts them; nil when it can't tell.
    var readCodexTrust: (_ hooksFile: URL) -> Bool? = { CodexHookTrust.droppyHooksTrusted(hooksFile: $0) }
    var now: () -> Date = Date.init

    var stableHook: URL { home.appendingPathComponent(".notchagent/bin/agent-hook") }
    private var record: URL { home.appendingPathComponent(".notchagent/hook-install.json") }

    func configFile(_ agent: Agent) -> URL {
        agent == .claude ? home.appendingPathComponent(".claude/settings.json") : home.appendingPathComponent(".codex/hooks.json")
    }

    /// What docs/agent-hook.md installs.
    static func entries(_ agent: Agent) -> [Entry] {
        switch agent {
        case .claude:
            [Entry(event: "SessionStart", matcher: nil, timeout: 5), Entry(event: "UserPromptSubmit", matcher: nil, timeout: 5),
             Entry(event: "PostToolUse", matcher: "*", timeout: 5), Entry(event: "PostToolUseFailure", matcher: "*", timeout: 5),
             Entry(event: "PermissionRequest", matcher: "*", timeout: 600), Entry(event: "Stop", matcher: nil, timeout: 5),
             Entry(event: "SessionEnd", matcher: nil, timeout: 5)]
        case .codex:
            [Entry(event: "PermissionRequest", matcher: "*", timeout: 600), Entry(event: "PostToolUse", matcher: "*", timeout: 5),
             Entry(event: "SessionStart", matcher: nil, timeout: 5), Entry(event: "UserPromptSubmit", matcher: nil, timeout: 5),
             Entry(event: "Stop", matcher: nil, timeout: 5)]
        }
    }

    func command(_ agent: Agent) -> String { "\"\(stableHook.path)\" --agent \(agent.rawValue)" }

    /// A command Droppy wrote at any time: its hook, wherever it lived, for this agent.
    static func isDroppyCommand(_ command: String, agent: Agent) -> Bool {
        command.contains("agent-hook\" --agent \(agent.rawValue)") || command.hasSuffix("agent-hook --agent \(agent.rawValue)")
    }

    // MARK: Status

    func status(_ agent: Agent) -> Status {
        var status = Status()
        status.reachable = isListening()
        guard let config = try? load(configFile(agent)) else { return status }
        let ours = droppyCommands(in: config, agent: agent)
        let wanted = command(agent)
        let wantedEntries = Dictionary(Self.entries(agent).map { ($0.event, $0) }, uniquingKeysWith: { first, _ in first })
        // A Droppy entry with a changed timeout or matcher is no use: the
        // approval card would time out before a person could answer it.
        func isCurrent(_ found: Found) -> Bool {
            guard let entry = wantedEntries[found.event] else { return false }
            return found.command == wanted && found.matcher == entry.matcher && found.timeout == entry.timeout
        }
        status.stale = ours.contains { !isCurrent($0) }
        status.installed = Self.entries(agent).allSatisfy { entry in
            ours.contains { $0.event == entry.event && isCurrent($0) }
        }
        let hookMatches: Bool = {
            guard FileManager.default.isExecutableFile(atPath: stableHook.path) else { return false }
            guard let source = hookSource else { return true }
            return FileManager.default.contentsEqual(atPath: source.path, andPath: stableHook.path)
        }()
        status.current = status.installed && hookMatches
        if agent == .codex, status.installed { status.trusted = readCodexTrust(configFile(.codex)) ?? true }
        return status
    }

    // MARK: Connect / Repair

    /// Installs or repairs: copies the hook, then replaces Droppy's entries
    /// (old ones included) with the current set. Other hooks are untouched.
    @discardableResult
    func connect(_ agent: Agent) throws -> Report {
        guard let hookSource, FileManager.default.fileExists(atPath: hookSource.path) else { throw Failure.noHookSource }
        let file = configFile(agent)
        // A config Droppy can't read is never rewritten.
        var config: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            guard let loaded = try? load(file) else { throw Failure.unreadableConfig(file.path) }
            config = loaded
        }
        var report = Report()
        report.backup = try backup(file)
        try installHook(from: hookSource)
        config = Self.removingDroppy(from: config, agent: agent)
        var hooks = config["hooks"] as? [String: Any] ?? [:]
        for entry in Self.entries(agent) {
            var groups = hooks[entry.event] as? [[String: Any]] ?? []
            var group: [String: Any] = ["hooks": [["type": "command", "command": command(agent), "timeout": entry.timeout]]]
            if let matcher = entry.matcher { group["matcher"] = matcher }
            groups.append(group)
            hooks[entry.event] = groups
        }
        config["hooks"] = hooks
        try save(config, to: file)
        if let backup = report.backup { try remember(agent, backup: backup) }
        if agent == .codex { report.trustRecorded = recordCodexTrust(file) }
        return report
    }

    // MARK: Disconnect

    /// Takes Droppy's entries out. When nothing else in the file changed
    /// since Connect, the backup Connect made is put back exactly; otherwise
    /// only Droppy's entries are removed, so later edits by others survive.
    @discardableResult
    func disconnect(_ agent: Agent) throws -> Report {
        let file = configFile(agent)
        guard FileManager.default.fileExists(atPath: file.path) else { return Report() }
        let current = try load(file)
        var report = Report()
        report.backup = try backup(file, suffix: "-disconnect")
        let withoutUs = Self.removingDroppy(from: current, agent: agent)
        if let original = remembered(agent), FileManager.default.fileExists(atPath: original.path),
           let saved = try? load(original),
           NSDictionary(dictionary: Self.removingDroppy(from: saved, agent: agent)).isEqual(to: withoutUs),
           droppyCommands(in: saved, agent: agent).isEmpty {
            try Data(contentsOf: original).write(to: file, options: .atomic)
            report.restoredBackup = true
        } else {
            try save(withoutUs, to: file)
        }
        try forget(agent)
        return report
    }

    // MARK: Editing

    private struct Found {
        let event: String
        let command: String
        let matcher: String?
        let timeout: Int?
    }

    private func droppyCommands(in config: [String: Any], agent: Agent) -> [Found] {
        let hooks = config["hooks"] as? [String: Any] ?? [:]
        return hooks.flatMap { event, value -> [Found] in
            (value as? [[String: Any]] ?? []).flatMap { group in
                (group["hooks"] as? [[String: Any]] ?? []).compactMap { hook in
                    guard let command = hook["command"] as? String, Self.isDroppyCommand(command, agent: agent) else { return nil }
                    return Found(event: event, command: command, matcher: group["matcher"] as? String, timeout: hook["timeout"] as? Int)
                }
            }
        }
    }

    /// The config with every Droppy entry for `agent` gone; empty groups and events go too.
    static func removingDroppy(from config: [String: Any], agent: Agent) -> [String: Any] {
        guard var hooks = config["hooks"] as? [String: Any] else { return config }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let kept = groups.compactMap { group -> [String: Any]? in
                guard let list = group["hooks"] as? [[String: Any]] else { return group }
                let others = list.filter { !isDroppyCommand($0["command"] as? String ?? "", agent: agent) }
                if others.count == list.count { return group }
                if others.isEmpty { return nil }
                var copy = group
                copy["hooks"] = others
                return copy
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        var copy = config
        copy["hooks"] = hooks
        return copy
    }

    private func load(_ file: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: file)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadableConfig(file.path) }
        return object
    }

    private func save(_ config: [String: Any], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: file, options: .atomic)
        if let permissions = attributes?[.posixPermissions] {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        }
    }

    /// `<file>.bak-droppy-20261111-183850`; nil when there's no file yet.
    private func backup(_ file: URL, suffix: String = "") throws -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var target = URL(fileURLWithPath: file.path + ".bak-droppy-\(formatter.string(from: now()))\(suffix)")
        var counter = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = URL(fileURLWithPath: file.path + ".bak-droppy-\(formatter.string(from: now()))\(suffix)-\(counter)")
            counter += 1
        }
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }

    private func installHook(from source: URL) throws {
        let folder = stableHook.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.deletingLastPathComponent().path)
        let staging = folder.appendingPathComponent(".agent-hook.new")
        try? FileManager.default.removeItem(at: staging)
        try FileManager.default.copyItem(at: source, to: staging)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
        _ = try FileManager.default.replaceItemAt(stableHook, withItemAt: staging)
    }

    // MARK: Install record

    private func records() -> [String: String] {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: record))) as? [String: String] ?? [:]
    }

    private func remember(_ agent: Agent, backup: URL) throws {
        var all = records()
        // The first backup is the one from before Droppy was ever added.
        if all[agent.rawValue] == nil { all[agent.rawValue] = backup.path }
        try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: record, options: .atomic)
    }

    private func remembered(_ agent: Agent) -> URL? { records()[agent.rawValue].map(URL.init(fileURLWithPath:)) }

    private func forget(_ agent: Agent) throws {
        var all = records()
        all[agent.rawValue] = nil
        // Disconnect can be used on a config installed by hand, before this
        // app ever made ~/.notchagent for its install record.
        try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: record, options: .atomic)
    }

    /// This app's hook: in the bundle when installed, the repo's in development.
    static func bundledHook() -> URL? {
        if let url = Bundle.main.url(forResource: "agent-hook", withExtension: nil) { return url }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bin/agent-hook")
        return FileManager.default.fileExists(atPath: repo.path) ? repo : nil
    }

    static var live: AgentHookInstaller { AgentHookInstaller(home: AppRuntime.home, hookSource: bundledHook()) }
}

/// Codex asks before running a hook it hasn't seen. Trust is recorded through
/// Codex's own app server (`hooks/list` for the current hashes, then
/// `config/batchWrite` under `hooks.state`), the same thing its hooks screen does.
enum CodexHookTrust {
    static func codexBinary(home: URL = AppRuntime.home,
                            exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        AgentTerminalLauncher.cliPath(for: .codex, home: home, exists: exists)
    }

    /// Droppy's entries in `hooksFile`, as Codex lists them.
    static func droppyHooks(hooksFile: URL) -> [[String: Any]]? {
        guard let reply = call([("hooks/list", [:])]).first,
              let data = (reply["result"] as? [String: Any])?["data"] as? [[String: Any]] else { return nil }
        let hooks = data.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
        return hooks.filter { hook in
            (hook["sourcePath"] as? String) == hooksFile.path && AgentHookInstaller.isDroppyCommand(hook["command"] as? String ?? "", agent: .codex)
        }
    }

    static func droppyHooksTrusted(hooksFile: URL) -> Bool? {
        guard let hooks = droppyHooks(hooksFile: hooksFile), !hooks.isEmpty else { return nil }
        return hooks.allSatisfy { $0["trustStatus"] as? String == "trusted" }
    }

    static func trustDroppyHooks(hooksFile: URL) -> Bool {
        guard let hooks = droppyHooks(hooksFile: hooksFile), !hooks.isEmpty else { return false }
        var table: [String: Any] = [:]
        for hook in hooks {
            guard let key = hook["key"] as? String, let hash = hook["currentHash"] as? String else { continue }
            table[key] = ["enabled": true, "trusted_hash": hash]
        }
        let edit: [String: Any] = ["edits": [["keyPath": "hooks.state", "mergeStrategy": "upsert", "value": table]]]
        guard let reply = call([("config/batchWrite", edit)]).first,
              (reply["result"] as? [String: Any])?["status"] as? String == "ok" else { return false }
        return droppyHooksTrusted(hooksFile: hooksFile) == true
    }

    /// Runs `codex app-server`, initializes, sends each request and returns the replies.
    static func call(_ requests: [(String, [String: Any])], timeout: TimeInterval = 20) -> [[String: Any]] {
        guard let binary = codexBinary() else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server"]
        process.currentDirectoryURL = AppRuntime.home
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        defer { process.terminate() }
        func send(_ object: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: object) { input.fileHandleForWriting.write(data + Data([10])) }
        }
        var buffer = Data()
        func reply(to id: Int) -> [String: Any]? {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["id"] as? Int == id { return object }
                }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { return nil }
                buffer.append(chunk)
            }
            return nil
        }
        send(["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["clientInfo": ["name": "droppy", "version": "1.0"]]])
        guard reply(to: 0) != nil else { return [] }
        send(["jsonrpc": "2.0", "method": "initialized"])
        var replies: [[String: Any]] = []
        for (index, request) in requests.enumerated() {
            send(["jsonrpc": "2.0", "id": index + 1, "method": request.0, "params": request.1])
            guard let answer = reply(to: index + 1) else { break }
            replies.append(answer)
        }
        return replies
    }
}

/// Hook status for the UI: worked out off the main thread (asking Codex about
/// trust starts its app server), then published.
@MainActor
final class AgentHookCenter: ObservableObject {
    static let shared = AgentHookCenter()

    @Published private(set) var statuses: [AgentHookInstaller.Agent: AgentHookInstaller.Status] = [:]
    @Published private(set) var busy: AgentHookInstaller.Agent?
    @Published private(set) var message: String?
    private var lastRefresh: Date?

    /// Whether the agent's command-line tool is on this Mac at all.
    static func cliInstalled(_ agent: AgentHookInstaller.Agent, home: URL = AppRuntime.home,
                             exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> Bool {
        AgentTerminalLauncher.cliPath(for: agent == .claude ? .claude : .codex, home: home, exists: exists) != nil
    }

    private var previewMode = false

    /// Fixed statuses for snapshots.
    func seedForPreview(_ statuses: [AgentHookInstaller.Agent: AgentHookInstaller.Status], message: String? = nil) {
        previewMode = true
        self.statuses = statuses
        self.message = message
    }

    func refresh(force: Bool = false) {
        guard !AppRuntime.isIsolated, !previewMode else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 30 { return }
        lastRefresh = Date()
        let listening = AgentHub.shared.isListening
        Task.detached(priority: .utility) {
            var installer = AgentHookInstaller.live
            installer.isListening = { listening }
            var result: [AgentHookInstaller.Agent: AgentHookInstaller.Status] = [:]
            for agent in AgentHookInstaller.Agent.allCases { result[agent] = installer.status(agent) }
            let found = result
            await MainActor.run { self.statuses = found }
        }
    }

    func connect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: true) }
    func disconnect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: false) }

    private func run(_ agent: AgentHookInstaller.Agent, connecting: Bool) {
        guard busy == nil, !AppRuntime.isIsolated else { return }
        busy = agent
        message = nil
        Task.detached(priority: .userInitiated) {
            let installer = AgentHookInstaller.live
            let text: String
            do {
                if connecting {
                    let report = try installer.connect(agent)
                    let backup = report.backup.map { " Backup: \(($0.path as NSString).abbreviatingWithTildeInPath)." } ?? ""
                    let trust = report.trustRecorded == false ? " Codex didn't confirm trust; open Codex's hooks screen to trust it." : ""
                    text = "\(agent.displayName) connected.\(backup)\(trust) New sessions use it; running ones need a restart."
                } else {
                    let report = try installer.disconnect(agent)
                    text = report.restoredBackup
                        ? "\(agent.displayName) disconnected: the backup from before Connect was put back."
                        : "\(agent.displayName) disconnected: Droppy's entries were removed and everything else kept."
                }
            } catch AgentHookInstaller.Failure.unreadableConfig(let path) {
                text = "Couldn't read \((path as NSString).abbreviatingWithTildeInPath), so it was left alone."
            } catch AgentHookInstaller.Failure.noHookSource {
                text = "This copy of Droppy doesn't include the hook. Reinstall it from the repo."
            } catch {
                text = "Couldn't change \(agent.displayName)'s settings: \(error.localizedDescription)"
            }
            await MainActor.run {
                self.busy = nil
                self.message = text
                self.refresh(force: true)
            }
        }
    }
}

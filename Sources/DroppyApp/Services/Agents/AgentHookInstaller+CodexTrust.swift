import Foundation

/// Codex asks before running a hook it hasn't seen. Trust is recorded through
/// Codex's own app server (`hooks/list` for the current hashes, then
/// `config/batchWrite` under `hooks.state`), the same thing its hooks screen does.
enum CodexHookTrust {
    static func codexBinary(home: URL = AppRuntime.home) -> String? {
        AgentTerminalLauncher.cliPath(for: .codex, home: home)
    }

    static func codexBinary(home: URL = AppRuntime.home, exists: (String) -> Bool) -> String? {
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
        let safeTimeout = (timeout.isFinite && timeout > 0) ? min(timeout, 300) : 20
        let killOnTimeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + safeTimeout, execute: killOnTimeout)
        defer {
            killOnTimeout.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        func send(_ object: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: object) {
                try? input.fileHandleForWriting.write(contentsOf: data + Data([10]))
            }
        }
        var buffer = Data()
        let maxBufferBytes = 4 * 1024 * 1024
        func reply(to id: Int) -> [String: Any]? {
            let deadline = Date().addingTimeInterval(safeTimeout)
            while Date() < deadline {
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["id"] as? Int == id { return object }
                }
                if buffer.count >= maxBufferBytes { return nil }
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

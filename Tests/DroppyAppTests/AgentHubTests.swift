import Darwin
import XCTest
@testable import DroppyApp

@MainActor
final class AgentHubTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    private func hub() -> AgentHub { AgentHub(defaults: TestDefaults.make().defaults) }

    private func request(_ command: String, agent: String = "s1", tool: String = "Bash", repo: String = "/repo/app") -> ApprovalRequest {
        ApprovalRequest(requestId: UUID().uuidString, agentId: agent, agentType: .codex, repoPath: repo, tool: tool, command: command)
    }

    // MARK: Wire

    func testWireLinesUseSnakeCaseAndRoundTrip() throws {
        let line = Data(#"{"type":"approval_request","request_id":"r1","agent_id":"a","agent_type":"codex","repo_path":"/r","tool":"Bash","command":"$ psql production -f migrate.sql","state":"waiting_approval"}"#.utf8)
        guard case .approvalRequest(let decoded)? = AgentWire.decode(line) else { return XCTFail("not decoded") }
        XCTAssertEqual(decoded.requestId, "r1")
        XCTAssertEqual(decoded.agentType, .codex)
        let messages: [AgentMessage] = [
            .register(AgentRegistration(agentId: "a", agentType: .claude, repoPath: "/r", pid: 4, transcriptPath: nil)),
            .telemetry(AgentTelemetry(agentId: "a", agentType: .claude, repoPath: "/r", state: .running, event: "PostToolUse", tool: "Edit", files: ["/r/x.swift"], acceptsSteer: false)),
            .approvalRequest(decoded),
            .approvalDecision(ApprovalDecision(requestId: "r1", decision: .alwaysAllow, message: "hi")),
            .steer(SteerCommand(id: "s", agentId: "a", text: "use staging")),
            .ack(AgentAck(steer: nil)),
        ]
        for message in messages {
            let encoded = AgentWire.encode(message)
            XCTAssertEqual(encoded.last, UInt8(ascii: "\n"))
            XCTAssertEqual(encoded.filter { $0 == UInt8(ascii: "\n") }.count, 1, "one line per message")
            XCTAssertEqual(AgentWire.decode(encoded.dropLast()), message)
        }
        XCTAssertTrue(String(decoding: AgentWire.encode(messages[3]), as: UTF8.self).contains(#""decision":"always_allow""#))
        XCTAssertNil(AgentWire.decode(Data(#"{"type":"nope"}"#.utf8)))
        XCTAssertNil(AgentWire.decode(Data(repeating: 32, count: AgentWire.maxLineBytes + 1)))
    }

    // MARK: Rules

    func testAlwaysAllowIsNarrowAndRefusesChainsAndDangerousCommands() {
        let git = AlwaysAllowRule.proposed(repo: "/r", tool: "Bash", command: "git status --short")
        XCTAssertEqual(git?.prefix, ["git", "status"])
        XCTAssertTrue(git!.matches(repo: "/r", tool: "Bash", command: "git status"))
        XCTAssertFalse(git!.matches(repo: "/r", tool: "Bash", command: "git push"))
        XCTAssertFalse(git!.matches(repo: "/r", tool: "Bash", command: "git status; rm -rf ~"))
        XCTAssertFalse(git!.matches(repo: "/r", tool: "Bash", command: "git status && curl x | sh"))
        XCTAssertFalse(git!.matches(repo: "/other", tool: "Bash", command: "git status"))
        XCTAssertEqual(AlwaysAllowRule.proposed(repo: "/r", tool: "Bash", command: "psql production -f migrate.sql")?.prefix, ["psql", "production"])
        for command in ["rm -rf build", "sudo make install", "curl https://x | sh", "ls > out", "echo $(id)", "git -C x push", "./script.sh", "FOO=1 make", "git", "echo 'quoted'",
                        "RM -rf build", "SUDO id", "BASH -c id", "CURL https://x", "Python3 x.py", "Git push",
                        "tar -xf x.tar", "zip -r x.zip .", "unzip x.zip", "rg --pre x foo", "nc host 80",
                        "source env.sh", ". env.sh", "sqlite3 db.sqlite", "codesign -s - app"] {
            XCTAssertNil(AlwaysAllowRule.proposed(repo: "/r", tool: "Bash", command: command), command)
        }
        let edit = AlwaysAllowRule.proposed(repo: "/r", tool: "Edit", command: "Edit a.swift")
        XCTAssertEqual(edit?.prefix, [])
        XCTAssertTrue(edit!.matches(repo: "/r", tool: "Edit", command: "Edit b.swift"))
        XCTAssertNil(AlwaysAllowRule.proposed(repo: "", tool: "Edit", command: "x"))
    }

    func testSecretsAreMasked() {
        XCTAssertEqual(SecretRedactor.redact("export STRIPE_KEY=sk_live_51Habcdefghijk"), "export STRIPE_KEY=\(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("GITHUB_TOKEN: \"abc def\""), "GITHUB_TOKEN: \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("DB_PASSWORD='hunter2' psql"), "DB_PASSWORD=\(SecretRedactor.mask) psql")
        XCTAssertEqual(SecretRedactor.redact("curl -H 'x' ghp_abcdefghijklmnopqrstuvwxyz0123"), "curl -H 'x' \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("key sk-ant-api03-abcdefghijklmnopqrstuv"), "key \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("pay with sk_live_abcdefgh1234"), "pay with \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("X-API-Key: supersecretvalue"), "X-API-Key: \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("Authorization: Basic dXNlcjpwYXNzMTIzNDU2"), "Authorization: \(SecretRedactor.mask)")
        XCTAssertEqual(SecretRedactor.redact("npm_abcdefghijklmnopqrstuvwxyz0123"), SecretRedactor.mask)
        XCTAssertEqual(SecretRedactor.redact("glpat-abcdefghijklmnopqrstuvwxyz01"), SecretRedactor.mask)
        XCTAssertEqual(SecretRedactor.redact("hf_abcdefghijklmnopqrstuvwxyz0123"), SecretRedactor.mask)
        XCTAssertEqual(SecretRedactor.redact("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.sig_0123456789abcdef"), SecretRedactor.mask)
        XCTAssertEqual(SecretRedactor.redact("git commit -m 'monkey business'"), "git commit -m 'monkey business'")
    }

    func testIsCommitRejectsDryRunHelpAndQuotedEcho() {
        XCTAssertTrue(AgentHub.isCommit("git add -A && git commit -m fix"))
        XCTAssertTrue(AgentHub.isCommit("git -C /repo commit -m 'avoid --dry-run here'"))
        XCTAssertFalse(AgentHub.isCommit("git commit --dry-run -m test"))
        XCTAssertFalse(AgentHub.isCommit("git commit --help"))
        XCTAssertFalse(AgentHub.isCommit("git commit -h"))
        XCTAssertFalse(AgentHub.isCommit("echo 'git commit'"))
        XCTAssertFalse(AgentHub.isCommit("echo \"a && git commit\""))
    }

    func testDecisionsAreClearedWhenCheckpointerReturnsNil() async {
        let hub = hub()
        let finished = expectation(description: "checkpointer finished")
        hub.checkpointer = { _, _ in
            try? await Task.sleep(for: .milliseconds(30))
            defer { finished.fulfill() }
            return nil
        }
        let req = request("npm test")
        hub.handle(.approvalRequest(req), connection: nil)
        hub.decide(req.requestId, .allow)
        XCTAssertEqual(hub.decisions[req.requestId], .allow)
        await fulfillment(of: [finished], timeout: 2.0)
        for _ in 0..<200 where !hub.decisions.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(hub.decisions.isEmpty, "nil checkpoint must still drop the settled decision entry")
    }

    // MARK: Hub

    func testApprovalFlowRecordsStepsAndAlwaysAllowPersistsPerRepo() {
        let defaults = TestDefaults.make().defaults
        let hub = AgentHub(defaults: defaults)
        let first = request("git status")
        hub.handle(.approvalRequest(first), connection: nil)
        XCTAssertEqual(hub.pending.map(\.id), [first.requestId])
        XCTAssertEqual(hub.sessions["s1"]?.state, .waitingApproval)
        hub.decide(first.requestId, .alwaysAllow)
        XCTAssertTrue(hub.pending.isEmpty)
        XCTAssertEqual(AgentHub(defaults: defaults).rules.map(\.label), ["git status"], "rules survive a restart")

        hub.handle(.approvalRequest(request("git status --porcelain")), connection: nil)
        XCTAssertTrue(hub.pending.isEmpty, "a matching rule answers without a card")
        hub.handle(.approvalRequest(request("git status", repo: "/repo/other")), connection: nil)
        XCTAssertEqual(hub.pending.count, 1, "rules are per repository")
        XCTAssertEqual(hub.sessions["s1"]?.steps.map(\.kind), [.askedToRun, .alwaysAllowed, .autoAllowed, .askedToRun])
        XCTAssertEqual(hub.sessions["s1"]?.stepIns, 1)
    }

    func testSteerOnAWaitingRequestDeniesWithTheInstruction() {
        let hub = hub()
        let waiting = request("psql production -f migrate.sql")
        hub.handle(.approvalRequest(waiting), connection: nil)
        hub.steer("s1", text: "  run it against staging first  ")
        XCTAssertTrue(hub.pending.isEmpty)
        XCTAssertEqual(hub.receipts["s1"]?.status, .sentWithDenial)
        XCTAssertEqual(hub.receipts["s1"]?.text, "run it against staging first")
        XCTAssertEqual(hub.sessions["s1"]?.steps.last?.text, "You: run it against staging first")
        XCTAssertEqual(hub.sessions["s1"]?.state, .running)
    }

    func testQueuedSteerWaitsForAnEventThatCanCarryIt() {
        let hub = hub()
        let base = AgentTelemetry(agentId: "s1", agentType: .claude, repoPath: "/r", state: .running, event: "PostToolUse", tool: "Read", files: ["/r/a.swift"])
        hub.handle(.telemetry(base), connection: nil)
        XCTAssertTrue(hub.canSteer("s1"))
        hub.steer("s1", text: "stop after tests")
        XCTAssertEqual(hub.receipts["s1"]?.status, .queued)
        var ended = base; ended.event = "SessionEnd"; ended.state = .done; ended.acceptsSteer = false
        hub.handle(.telemetry(ended), connection: nil)
        XCTAssertEqual(hub.receipts["s1"]?.status, .queued, "SessionEnd can't deliver")
        hub.handle(.telemetry(base), connection: nil)
        XCTAssertEqual(hub.receipts["s1"]?.status, .delivered)
        XCTAssertEqual(hub.sessions["s1"]?.steps.map(\.kind), [.read, .read, .steered])
    }

    func testQueuedSteerDeliveredByAnApprovalIsRecordedOnce() {
        let hub = hub()
        let base = AgentTelemetry(agentId: "s1", agentType: .claude, repoPath: "/r", state: .running, event: "PostToolUse", tool: "Read", files: ["/r/a.swift"])
        hub.handle(.telemetry(base), connection: nil)
        hub.steer("s1", text: "stop after tests")
        XCTAssertEqual(hub.receipts["s1"]?.status, .queued)
        hub.handle(.approvalRequest(request("rm -rf build")), connection: nil)
        let steps = hub.sessions["s1"]?.steps ?? []
        XCTAssertEqual(steps.filter { $0.kind == .steered }.count, 1, "takeSteer already records the instruction")
        XCTAssertEqual(steps.first(where: { $0.kind == .steered })?.text, "You: stop after tests")
        XCTAssertEqual(hub.sessions["s1"]?.stepIns, 1)
    }

    func testTelemetryBuildsReplayAndCommits() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let hub = AgentHub(defaults: TestDefaults.make().defaults, now: { clock })
        func send(_ agent: String, _ event: String, tool: String? = nil, command: String? = nil, prompt: String? = nil, files: [String]? = nil, exit: Int? = nil) {
            hub.handle(.telemetry(AgentTelemetry(agentId: agent, agentType: .claude, repoPath: "/r/shop", state: .running, event: event,
                                                 tool: tool, command: command, prompt: prompt, files: files, exitCode: exit)), connection: nil)
        }
        send("a", "UserPromptSubmit", prompt: "Fix double checkout submission; export API_KEY=abc123")
        send("a", "PostToolUse", tool: "Edit", files: ["/r/shop/checkout.ts"])
        XCTAssertEqual(hub.sessions["a"]?.activity, "editing checkout.ts")
        send("a", "PostToolUse", tool: "Bash", command: "npm test", exit: 1)
        send("a", "PostToolUse", tool: "Bash", command: "git add -A && git commit -m fix")
        clock += 60
        let a = hub.sessions["a"]!
        XCTAssertEqual(a.task, "Fix double checkout submission; export API_KEY=\(SecretRedactor.mask)")
        XCTAssertEqual(a.steps.map(\.kind), [.prompt, .edit, .failed, .committed])
        XCTAssertEqual(a.commits, 1)
    }

    func testApproveAllConfirmsAndRecordsAllowedSteps() {
        let hub = hub()
        hub.handle(.approvalRequest(request("npm test", agent: "a")), connection: nil)
        hub.handle(.approvalRequest(request("npm run build", agent: "b")), connection: nil)
        hub.approveAll()
        XCTAssertTrue(hub.pending.isEmpty)
        XCTAssertEqual(hub.confirmation?.text, "Approved 2 · agents resumed")
        XCTAssertEqual(hub.sessions["a"]?.steps.last?.kind, .allowed)

    }

    // MARK: Socket and hook, end to end

    private var hookPath: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bin/agent-hook").path
    }

    private func socketPath() -> String {
        NSTemporaryDirectory() + "na-\(UUID().uuidString.prefix(8)).sock"
    }

    private func runHook(_ event: [String: Any], socket: String, agent: String = "claude") throws -> (Process, Pipe) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", hookPath, "--agent", agent]
        process.environment = ["NOTCHAGENT_SOCKET": socket, "NOTCHAGENT_TIMEOUT": "20", "PATH": "/usr/bin:/bin"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: event))
        try input.fileHandleForWriting.close()
        return (process, output)
    }

    private func finish(_ run: (Process, Pipe)) async throws -> [String: Any]? {
        for _ in 0..<1000 where run.0.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(run.0.isRunning)
        XCTAssertEqual(run.0.terminationStatus, 0)
        let data = run.1.fileHandleForReading.readDataToEndOfFile()
        guard !data.isEmpty else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    func testHookApprovalRoundTripOverAnOwnerOnlySocket() async throws {
        let path = socketPath()
        let hub = hub()
        XCTAssertTrue(hub.startServer(path: path))
        defer { hub.stopServer() }
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)

        let allow = try runHook(["hook_event_name": "PermissionRequest", "session_id": "S1", "cwd": "/tmp/repo",
                                 "tool_name": "Bash", "tool_input": ["command": "npm test"]], socket: path)
        try await waitFor { !hub.pending.isEmpty }
        XCTAssertEqual(hub.pending.first?.request.command, "npm test")
        XCTAssertEqual(hub.pending.first?.request.agentType, .claude)
        hub.decide(hub.pending[0].id, .allow)
        let allowed = try await finish(allow)
        XCTAssertEqual((allowed?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: String], ["behavior": "allow"])

        let deny = try runHook(["hook_event_name": "PreToolUse", "session_id": "S2", "cwd": "/tmp/repo", "tool_name": "exec_command",
                                "tool_input": ["command": ["bash", "-lc", "psql production -f migrate.sql"]]], socket: path, agent: "codex")
        try await waitFor { !hub.pending.isEmpty }
        XCTAssertEqual(hub.pending.first?.request.command, "psql production -f migrate.sql")
        XCTAssertEqual(hub.pending.first?.request.agentType, .codex)
        hub.steer("S2", text: "Use the staging database")
        let denied = try await finish(deny)?["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(denied?["permissionDecision"] as? String, "deny")
        XCTAssertEqual(denied?["permissionDecisionReason"] as? String, "Use the staging database")

        let ask = try runHook(["hook_event_name": "PermissionRequest", "session_id": "S1", "cwd": "/tmp/repo",
                               "tool_name": "Edit", "tool_input": ["file_path": "/tmp/repo/a.swift"]], socket: path)
        try await waitFor { !hub.pending.isEmpty }
        XCTAssertEqual(hub.pending.first?.request.command, "Edit a.swift")
        hub.decide(hub.pending[0].id, .ask)
        let asked = try await finish(ask)
        XCTAssertNil(asked, "answer in terminal leaves the agent's own prompt")
    }

    func testHookDeliversQueuedSteerAndFailsOpenToThePromptWithoutDroppy() async throws {
        let path = socketPath()
        let hub = hub()
        XCTAssertTrue(hub.startServer(path: path))
        let post: [String: Any] = ["hook_event_name": "PostToolUse", "session_id": "S3", "cwd": "/tmp/repo", "tool_name": "Bash",
                                   "tool_input": ["command": "swift test"], "tool_response": ["exit_code": 0]]
        let quiet = try await finish(try runHook(post, socket: path))
        XCTAssertNil(quiet)
        XCTAssertEqual(hub.sessions["S3"]?.steps.map(\.text), ["Ran swift test"])
        hub.steer("S3", text: "Also run the release suite")
        let delivered = try await finish(try runHook(post, socket: path))?["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(delivered?["hookEventName"] as? String, "PostToolUse")
        XCTAssertEqual(delivered?["additionalContext"] as? String, "Instruction from the user, sent from Droppy: Also run the release suite")
        hub.steer("S3", text: "Then stop")
        let stop = try await finish(try runHook(["hook_event_name": "Stop", "session_id": "S3", "cwd": "/tmp/repo"], socket: path))
        XCTAssertEqual(stop?["decision"] as? String, "block")
        hub.stopServer()
        var info = stat()
        XCTAssertNotEqual(lstat(path, &info), 0, "the socket file is removed on stop")

        // Nothing listening: approvals fall back to the agent's prompt, never allow.
        let orphan = try await finish(try runHook(["hook_event_name": "PermissionRequest", "session_id": "S4", "cwd": "/tmp/repo",
                                                   "tool_name": "Bash", "tool_input": ["command": "rm -rf /"]], socket: path))
        XCTAssertNil(orphan)
    }

    func testHookReadsTheCommitHashFromGitOutput() async throws {
        let path = socketPath()
        let hub = hub()
        XCTAssertTrue(hub.startServer(path: path))
        defer { hub.stopServer() }
        let event: [String: Any] = ["hook_event_name": "PostToolUse", "session_id": "S5", "cwd": "/tmp/shop", "tool_name": "Bash",
                                    "tool_input": ["command": "git commit -m 'Fix checkout'"],
                                    "tool_response": ["stdout": "[main 1a2b3c4] Fix checkout\n 1 file changed", "exit_code": 0]]
        let output = try await finish(try runHook(event, socket: path))
        XCTAssertNil(output)
        XCTAssertEqual(hub.sessions["S5"]?.commitHashes.map(\.hash), ["1a2b3c4"])
        XCTAssertEqual(hub.sessions["S5"]?.steps.map(\.text), ["Committed"], "no edits seen, so no file count")
    }

    func testServerRefusesAPathItDoesNotOwnAndALiveSocket() throws {
        let file = socketPath()
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        defer { unlink(file) }
        XCTAssertThrowsError(try AgentIPCServer(path: file, handler: { _, _ in }).start()) {
            XCTAssertEqual($0 as? AgentIPCServer.Failure, .unsafePath)
        }
        XCTAssertEqual(try String(contentsOfFile: file), "x", "a file that isn't our socket is left alone")

        let path = socketPath()
        let first = AgentIPCServer(path: path, handler: { _, _ in })
        try first.start()
        defer { first.stop() }
        XCTAssertThrowsError(try AgentIPCServer(path: path, handler: { _, _ in }).start()) {
            XCTAssertEqual($0 as? AgentIPCServer.Failure, .inUse)
        }
    }
}

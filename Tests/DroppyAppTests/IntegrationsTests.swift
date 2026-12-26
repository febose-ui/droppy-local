import AppKit
import Foundation
import os
import XCTest
@testable import DroppyApp

@MainActor
final class IntegrationsTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: - URL scheme

    func testURLRoutingParsesEverySupportedCommand() {
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/island"), .success(.openIsland))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/settings"), .success(.openSettings))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=agents"), .success(.openPage(tab: "agents")))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://copy/text?text=hello%20world"), .success(.copyText("hello world")))

        let fileA = URL(fileURLWithPath: "/tmp/a.txt")
        let fileB = URL(fileURLWithPath: "/tmp/b.txt")
        let url = "droppy-local://add/tray?url=\(fileA.absoluteString)&url=\(fileB.absoluteString)"
        XCTAssertEqual(DroppyURLRouter.parse(url), .success(.addToTray(files: [fileA, fileB])))
    }

    func testURLRoutingRejectsInvalidCommands() {
        let cases: [(String, DroppyURLRouteError)] = [
            ("https://open/island", .unsupportedScheme),
            ("droppy-local://stranger/island", .unknownHost),
            ("droppy-local://open/unknown", .unknownPath),
            ("droppy-local://user@open/island", .unexpectedUserInfo),
            ("droppy-local://open:1234/island", .unexpectedPort),
            ("droppy-local://open/island#x", .unexpectedFragment),
            ("droppy-local://open/page?tab=not-a-tab", .invalidTab),
            ("droppy-local://open/page?tab=agents&extra=1", .unexpectedQueryKey("extra")),
            ("droppy-local://open/page", .missingValue("tab")),
            ("droppy-local://add/tray?url=https://example.com/a.txt", .invalidFileURL),
            ("droppy-local://copy/text?text=", .emptyText),
            ("droppy-local://copy/text?text=a&text=b", .duplicateValue("text")),
            ("droppy-local://copy/text?text", .missingValue("text")),
            ("droppy-local://open/page?tab", .missingValue("tab")),
            ("droppy-local://open/settings?route", .missingValue("route")),
            ("droppy-local://open/settings?route&route=general", .duplicateValue("route")),
            ("droppy-local://open/page?tab&tab=notes", .duplicateValue("tab")),
            ("droppy-local://copy/text?text&text=hi", .duplicateValue("text")),
            ("droppy-local://add/tray?url&url=file:///tmp/a.txt", .missingValue("url")),
            ("droppy-local://add/tray?url=file://evil.example/etc/passwd", .invalidFileURL),
            ("droppy-local://open/island?x=1", .unexpectedQueryKey("x")),
        ]
        for (input, expected) in cases {
            switch DroppyURLRouter.parse(input) {
            case .failure(let error):
                XCTAssertEqual(error, expected, "for \(input)")
            case .success(let command):
                XCTFail("\(input) unexpectedly routed to \(command)")
            }
        }
    }

    func testURLRoutingRejectsOversizedTextAndTooManyFiles() {
        let long = String(repeating: "x", count: 4_001)
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://copy/text?text=\(long)"), .failure(.textTooLong))

        let files = (0..<17).map { "url=file%3A%2F%2F%2Ftmp%2F\($0).txt" }.joined(separator: "&")
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://add/tray?\(files)"), .failure(.tooManyFiles))
    }

    // MARK: - Finder Service / Info.plist

    func testServiceConfigurationConstantsMatchThePropertyList() throws {
        let source = URL(fileURLWithPath: #filePath)
        let root = source.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = root.appendingPathComponent("Sources/DroppyApp/Resources/Info.plist")
        guard FileManager.default.fileExists(atPath: plist.path) else {
            throw XCTSkip("Info.plist is not at the source-tree path in this checkout.")
        }
        let info = try XCTUnwrap(NSDictionary(contentsOf: plist) as? [String: Any])
        let types = try XCTUnwrap(info["CFBundleURLTypes"] as? [[String: Any]])
        XCTAssertTrue(types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(DroppyURLRouter.scheme) == true })
        let services = try XCTUnwrap(info["NSServices"] as? [[String: Any]])
        XCTAssertTrue(services.contains { service in
            service["NSMessage"] as? String == DroppyServiceProvider.message
                && service["NSPortName"] as? String == DroppyServiceProvider.portName
                && (service["NSSendFileTypes"] as? [String])?.contains(IntegrationServiceConfiguration.fileURLType) == true
                && ((service["NSMenuItem"] as? [String: Any])?["default"] as? String) == IntegrationServiceConfiguration.serviceMenuItem
        })
    }

    func testServiceExtractsOnlyRealFileURLs() throws {
        let board = TestDefaults.pasteboard()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("drop.txt")
        try Data("fixture".utf8).write(to: file)

        board.clearContents()
        board.writeObjects([file as NSURL])
        XCTAssertEqual(DroppyServiceProvider.fileURLs(from: board).map(\.path), [file.path])

        board.clearContents()
        board.setString("not a file", forType: .string)
        XCTAssertTrue(DroppyServiceProvider.fileURLs(from: board).isEmpty)
    }

    // MARK: - MCP protocol

    func testRequestParsingAcceptsValidRequests() throws {
        let request = try MCPProtocol.decodeRequest(requestData(method: "tools/list", token: "token", id: 7))
        XCTAssertEqual(request.id, 7)
        XCTAssertEqual(request.method, "tools/list")
        XCTAssertEqual(request.token, "token")
        XCTAssertTrue(request.params.isEmpty)

        let call = try MCPProtocol.parseToolCall(["name": "tray.add", "arguments": ["paths": ["/tmp/a"]]])
        XCTAssertEqual(call.name, "tray.add")
        XCTAssertEqual(call.arguments["paths"] as? [String], ["/tmp/a"])
    }

    func testRequestParsingRejectsMalformedInput() {
        let tooLarge = Data(repeating: 0x20, count: MCPProtocol.maxRequestBytes + 1)
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(tooLarge)) {
            XCTAssertEqual($0 as? MCPProtocolError, .tooLarge)
        }
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(Data("not json".utf8))) {
            XCTAssertEqual($0 as? MCPProtocolError, .malformedJSON)
        }
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(requestData(method: "tools/list", token: "t", version: "1.0"))) {
            XCTAssertEqual($0 as? MCPProtocolError, .invalidVersion)
        }
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(requestData(method: "tools/delete", token: "t"))) {
            XCTAssertEqual($0 as? MCPProtocolError, .invalidMethod)
        }
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(requestData(method: "tools/list", token: nil))) {
            XCTAssertEqual($0 as? MCPProtocolError, .missingToken)
        }
        XCTAssertThrowsError(try MCPProtocol.decodeRequest(requestData(method: "tools/list", token: "t", extra: true))) {
            XCTAssertEqual($0 as? MCPProtocolError, .unexpectedTopLevelKey("extra"))
        }
        XCTAssertThrowsError(try MCPProtocol.parseToolCall(["name": ""])) {
            XCTAssertEqual($0 as? MCPProtocolError, .invalidParams("name must be a non-empty string"))
        }
        XCTAssertThrowsError(try MCPProtocol.parseToolCall(["name": "x", "arguments": "bad"])) {
            XCTAssertEqual($0 as? MCPProtocolError, .invalidParams("arguments must be an object"))
        }
    }

    func testArgumentValidationRejectsUnsafeValues() {
        XCTAssertThrowsError(try MCPArguments.paths("paths", in: ["paths": ["relative/path"]]))
        XCTAssertThrowsError(try MCPArguments.paths("paths", in: ["paths": ["/tmp/a\0"]]))
        XCTAssertThrowsError(try MCPArguments.seconds(in: ["seconds": 0]))
        XCTAssertThrowsError(try MCPArguments.seconds(in: ["seconds": 86_401]))
        XCTAssertThrowsError(try MCPArguments.seconds(in: ["seconds": true]))
        XCTAssertThrowsError(try MCPArguments.seconds(in: ["seconds": false]))
        XCTAssertThrowsError(try MCPArguments.string("id", in: [:]))
        XCTAssertEqual(try MCPArguments.seconds(in: ["seconds": 90]), 90)
    }

    func testConstantTimeTokenComparison() {
        XCTAssertTrue(MCPProtocol.constantTimeEqual("secret", "secret"))
        XCTAssertFalse(MCPProtocol.constantTimeEqual("secret", "secreT"))
        XCTAssertFalse(MCPProtocol.constantTimeEqual("secret", "secret-extra"))
        XCTAssertFalse(MCPProtocol.constantTimeEqual("", "x"))
    }

    func testToolRegistrySeparatesReadsFromWrites() {
        XCTAssertEqual(Set(MCPToolRegistry.all.map(\.name)).count, MCPToolRegistry.all.count)
        let writeTools = Set(MCPToolRegistry.all.filter { !$0.readOnly }.map(\.name))
        XCTAssertEqual(writeTools, ["tray.add", "clipboard.copy", "timer.start", "timer.stop"])
        let listed = MCPToolRegistry.listPayload.payload["structuredContent"] as? [String: Any]
        XCTAssertEqual((listed?["tools"] as? [[String: Any]])?.count, MCPToolRegistry.all.count)
    }

    // MARK: - Approval gating (pure; no sockets)

    func testReadToolsWorkWithoutAnyApprovalCallback() async {
        let provider = FakeToolProvider()
        let engine = MCPEngine(token: "secret", provider: provider)
        let reply = result(of: await engine.handle(requestData(method: "tools/call", token: "secret",
                                                               params: ["name": "timer.status"])))
        XCTAssertEqual(reply["isError"] as? Bool, false)
        XCTAssertEqual(provider.calls, ["timer.status"])
    }

    func testDeniedApprovalPreventsTheWrite() async {
        let provider = FakeToolProvider()
        let engine = MCPEngine(token: "secret", provider: provider, onWriteApproval: { answer in answer(false) })
        let reply = result(of: await engine.handle(requestData(method: "tools/call", token: "secret",
                                                               params: ["name": "tray.add", "arguments": ["paths": ["/tmp/a"]]])))
        XCTAssertEqual(reply["isError"] as? Bool, true)
        XCTAssertTrue(provider.calls.isEmpty)
    }

    func testTimedOutApprovalPreventsTheWrite() async {
        let provider = FakeToolProvider()
        let engine = MCPEngine(token: "secret", provider: provider, approvalTimeout: 0.05,
                               onWriteApproval: { _ in })
        let reply = result(of: await engine.handle(requestData(method: "tools/call", token: "secret",
                                                               params: ["name": "clipboard.copy", "arguments": ["id": UUID().uuidString]])))
        XCTAssertEqual(reply["isError"] as? Bool, true)
        XCTAssertTrue(provider.calls.isEmpty)
    }

    func testApprovedWriteRuns() async {
        let provider = FakeToolProvider()
        let engine = MCPEngine(token: "secret", provider: provider, onWriteApproval: { answer in answer(true) })
        let reply = result(of: await engine.handle(requestData(method: "tools/call", token: "secret",
                                                               params: ["name": "timer.start", "arguments": ["seconds": 60]])))
        XCTAssertEqual(reply["isError"] as? Bool, false)
        XCTAssertEqual(provider.calls, ["timer.start"])
    }

    func testNonFiniteApprovalTimeoutDoesNotTrap() async {
        let provider = FakeToolProvider()
        let infEngine = MCPEngine(token: "secret", provider: provider, approvalTimeout: .infinity,
                                  onWriteApproval: { answer in answer(true) })
        let infReply = result(of: await infEngine.handle(requestData(method: "tools/call", token: "secret",
                                                                     params: ["name": "timer.start", "arguments": ["seconds": 60]])))
        XCTAssertEqual(infReply["isError"] as? Bool, false)

        let nanEngine = MCPEngine(token: "secret", provider: provider, approvalTimeout: .nan,
                                  onWriteApproval: { answer in answer(false) })
        let nanReply = result(of: await nanEngine.handle(requestData(method: "tools/call", token: "secret",
                                                                     params: ["name": "timer.start", "arguments": ["seconds": 60]])))
        XCTAssertEqual(nanReply["isError"] as? Bool, true)
    }

    func testWrongTokenIsRejectedBeforeAnyToolRuns() async {
        let provider = FakeToolProvider()
        let engine = MCPEngine(token: "secret", provider: provider, onWriteApproval: { answer in answer(true) })
        let object = response(of: await engine.handle(requestData(method: "tools/call", token: "wrong",
                                                                  params: ["name": "timer.start", "arguments": ["seconds": 60]])))
        XCTAssertEqual((object["error"] as? [String: Any])?["code"] as? Int, -32_001)
        XCTAssertTrue(provider.calls.isEmpty)
    }

    func testInitializeReportsLocalServerOnly() async {
        let engine = MCPEngine(token: "secret", provider: FakeToolProvider())
        let object = response(of: await engine.handle(requestData(method: "initialize", token: "secret")))
        let result = object["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2024-11-05")
        XCTAssertEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "droppy-local")
    }

    // MARK: - Disabled by default and timers

    func testMCPServerIsDisabledByDefault() {
        let defaults = TestDefaults.make().defaults
        XCTAssertFalse(IntegrationSettings.isMCPEnabled(defaults: defaults))
        let server = MCPServer(defaults: defaults)
        XCTAssertFalse(server.isEnabled)
        XCTAssertFalse(server.isRunning)
        XCTAssertFalse(server.start())
        XCTAssertNil(server.token)
        XCTAssertNil(server.port)
        XCTAssertFalse(server.isRunning)
    }

    func testTimerStoreCountsDownAndRejectsExpiry() {
        var now = Date(timeIntervalSince1970: 1_000_000)
        let store = IntegrationTimerStore { now }
        let id = store.start(seconds: 60, label: "Focus")
        XCTAssertEqual(store.status().first?.label, "Focus")
        XCTAssertEqual(store.status().first?.remaining ?? -1, 60, accuracy: 0.001)
        now = now.addingTimeInterval(30)
        XCTAssertEqual(store.status().first?.remaining ?? -1, 30, accuracy: 0.001)
        XCTAssertTrue(store.stop(id: id))
        XCTAssertTrue(store.status().isEmpty)

        _ = store.start(seconds: 1, label: "Short")
        now = now.addingTimeInterval(2)
        XCTAssertTrue(store.status().isEmpty)

        for index in 1...10 {
            _ = store.start(seconds: Double(index * 10), label: "T\(index)")
        }
        let capped = store.status(limit: 20)
        XCTAssertEqual(capped.count, IntegrationTimerStore.maximumTimers)
        XCTAssertEqual(capped.first?.label, "T3")
        XCTAssertEqual(capped.last?.label, "T10")
    }

    func testStdioTransportDropsOversizedLineThroughNewline() async throws {
        let seen = OSAllocatedUnfairLock<[Data]>(initialState: [])
        let input = Pipe()
        let output = Pipe()
        let transport = MCPStdioTransport(input: input.fileHandleForReading, output: output.fileHandleForWriting) { data in
            seen.withLock { $0.append(data) }
            return Data("{\"ok\":true}".utf8)
        }
        transport.start()
        defer { transport.stop() }

        var payload = Data(repeating: 0x61, count: MCPProtocol.maxRequestBytes + 12)
        payload.append(0x0A)
        payload.append(Data("{\"valid\":true}\n".utf8))
        let payloadData = payload
        let writer = input.fileHandleForWriting
        DispatchQueue.global(qos: .utility).async {
            try? writer.write(contentsOf: payloadData)
            try? writer.close()
        }

        let deadline = Date().addingTimeInterval(5)
        while seen.withLock({ $0.count }) == 0, Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        let received = seen.withLock { $0 }
        XCTAssertEqual(received, [Data("{\"valid\":true}".utf8)])
    }


    // MARK: - MCP loopback ownership

    /// Stopping the listener cancels accepted connection tasks and shuts down
    /// their blocking sockets. The final close still belongs to the serving
    /// task, so descriptor reuse cannot produce a double close.
    func testLoopbackStopShutsDownAcceptedClientTasks() async throws {
        let handlerStarted = OSAllocatedUnfairLock(initialState: false)
        let listener = MCPLoopbackListener(handler: { _ in
            handlerStarted.withLock { $0 = true }
            for _ in 0..<400 where !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            return Data("{\"ok\":true}".utf8)
        })
        let port = try XCTUnwrap(listener.start(), "loopback listener must bind")
        let client = try XCTUnwrap(connectLoopback(port: port), "loopback client must connect")
        defer { Darwin.close(client) }

        let bytes = Array("{}\n".utf8)
        let written = bytes.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
        XCTAssertEqual(written, bytes.count)
        let startDeadline = Date().addingTimeInterval(5)
        while !handlerStarted.withLock({ $0 }), Date() < startDeadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(handlerStarted.withLock { $0 }, "the client request must be in flight")

        listener.stop()
        let finishDeadline = Date().addingTimeInterval(5)
        while listener.activeClientCount != 0, Date() < finishDeadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(listener.activeClientCount, 0, "stop must finish the accepted connection task")
    }

    private func connectLoopback(port: UInt16) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = port.bigEndian
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    // MARK: - MCP stdio activation

    /// The launch gate is pure: the arg or the env var opts in, nothing else.
    func testStdioActivationGateReadsTheFlagAndTheVariable() {
        XCTAssertTrue(MCPServer.stdioRequested(arguments: ["Droppy", "--mcp-stdio"], environment: [:]))
        XCTAssertTrue(MCPServer.stdioRequested(arguments: ["Droppy", "--other", "--mcp-stdio"], environment: [:]))
        XCTAssertTrue(MCPServer.stdioRequested(arguments: ["Droppy"], environment: ["DROPPY_MCP_STDIO": "1"]))
        XCTAssertFalse(MCPServer.stdioRequested(arguments: ["Droppy"], environment: ["DROPPY_MCP_STDIO": "0"]))
        XCTAssertFalse(MCPServer.stdioRequested(arguments: ["Droppy"], environment: ["DROPPY_MCP_STDIO": "true"]))
        XCTAssertFalse(MCPServer.stdioRequested(arguments: ["Droppy"], environment: [:]))
        XCTAssertFalse(MCPServer.stdioRequested(arguments: ["Droppy", "--other"], environment: [:]))
    }

    /// An explicit stdio session runs even while the Settings switch is off —
    /// the launch flag is itself the opt-in — and leaves no preference behind.
    func testStdioSessionIsAnExplicitOptInThatStartsTheServer() throws {
        let defaults = TestDefaults.make().defaults
        let server = MCPServer(provider: FakeToolProvider(), defaults: defaults)
        defer { server.stop() }

        XCTAssertFalse(server.isEnabled, "the Settings switch stays off")
        XCTAssertFalse(server.start(), "start() still respects the Settings switch")
        XCTAssertFalse(server.startStdio(), "stdio needs a running engine")
        XCTAssertFalse(server.isStdioSession)

        let input = Pipe()
        let output = Pipe()
        XCTAssertTrue(server.startStdioSession(input: input.fileHandleForReading,
                                               output: output.fileHandleForWriting))
        XCTAssertTrue(server.isRunning)
        XCTAssertTrue(server.isStdioSession, "the launch-time session is owned by the pipe client")
        XCTAssertNotNil(server.port, "stdio joins the same loopback engine")
        XCTAssertNotNil(server.token)
        XCTAssertFalse(server.isEnabled, "the opt-in is per-launch, never persisted")
        server.stop()
        XCTAssertFalse(server.isStdioSession)
        try? input.fileHandleForWriting.close()
    }

    /// Opening Settings must not tear down a client that opted in with
    /// `--mcp-stdio` while the switch is off. An explicit switch-off with no
    /// pipe session still stops the server, as before.
    func testIntegrationsPaneAppearKeepsAliveStdioSession() {
        XCTAssertFalse(MCPServer.shouldStopOnPaneAppear(enabled: false, hasStdioSession: true))
        XCTAssertTrue(MCPServer.shouldStopOnPaneAppear(enabled: false, hasStdioSession: false))
        XCTAssertFalse(MCPServer.shouldStopOnPaneAppear(enabled: true, hasStdioSession: false))

        let defaults = TestDefaults.make().defaults
        let server = MCPServer(provider: FakeToolProvider(), defaults: defaults)
        defer { server.stop() }
        let input = Pipe()
        let output = Pipe()
        XCTAssertTrue(server.startStdioSession(input: input.fileHandleForReading,
                                               output: output.fileHandleForWriting))
        // This is the branch IntegrationsPane.onAppear takes with the switch
        // off: it must leave the launch-time session running.
        if MCPServer.shouldStopOnPaneAppear(enabled: false, hasStdioSession: server.isStdioSession) {
            server.stop()
        }
        XCTAssertTrue(server.isRunning)
        XCTAssertNotNil(server.token)
        try? input.fileHandleForWriting.close()
    }

    // MARK: - Helpers

    private func requestData(method: String, token: String?, id: Int = 1,
                             params: [String: Any]? = nil, version: String = "2.0",
                             extra: Bool = false) -> Data {
        var body: [String: Any] = ["jsonrpc": version, "id": id, "method": method]
        if let token { body["token"] = token }
        if let params { body["params"] = params }
        if extra { body["extra"] = "unexpected" }
        // swiftlint:disable:next force_try
        return try! JSONSerialization.data(withJSONObject: body)
    }

    private func response(of data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func result(of data: Data) -> [String: Any] {
        response(of: data)["result"] as? [String: Any] ?? [:]
    }
}

@MainActor
private final class FakeToolProvider: MCPToolProviding {
    private(set) var calls: [String] = []

    func perform(name: String, arguments: [String: Any]) throws -> MCPToolResult {
        calls.append(name)
        return MCPToolResult.text("ok \(name)")
    }
}

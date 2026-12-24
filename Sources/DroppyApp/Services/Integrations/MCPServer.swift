import Foundation
import Security
import SwiftUI

/// Opt-in local MCP server. Off until `settings.integrations.mcpEnabled` is
/// true. It listens on 127.0.0.1 only, generates a fresh token on every start,
/// exposes that token solely through this object (for the Settings pane) and
/// never writes it to disk or a log.
@MainActor
final class MCPServer: ObservableObject {
    static let enabledKey = IntegrationSettings.mcpEnabledKey
    static let shared = MCPServer()

    @Published private(set) var isRunning = false
    /// True while a `--mcp-stdio` session owns this engine. The Settings
    /// switch is independent of that launch-time opt-in, so closing or simply
    /// opening the Integrations pane must never tear a live session down.
    @Published private(set) var isStdioSession = false
    @Published private(set) var token: String?
    @Published private(set) var port: UInt16?
    @Published private(set) var statusMessage: String?

    /// The lead sets this to show the floating approval panel. Nil means every
    /// write is denied; nothing changes on disk without an explicit `true`.
    var onWriteApproval: MCPWriteApproval?
    var approvalTimeout: TimeInterval = 30

    private let provider: any MCPToolProviding
    private let defaults: UserDefaults
    private var engine: MCPEngine?
    private var listener: MCPLoopbackListener?
    private var stdio: MCPStdioTransport?

    init(provider: (any MCPToolProviding)? = nil, defaults: UserDefaults = .droppy) {
        self.provider = provider ?? DefaultMCPToolProvider(defaults: defaults)
        self.defaults = defaults
    }

    var isEnabled: Bool { IntegrationSettings.isMCPEnabled(defaults: defaults) }

    /// Call from app launch as well as the Settings pane so an enabled server
    /// comes back after a restart without the pane being opened.
    func startIfEnabled() {
        guard isEnabled else { return }
        start()
    }

    @discardableResult
    func start() -> Bool {
        guard isEnabled else {
            statusMessage = "The local MCP server is switched off."
            return false
        }
        return run()
    }

    @discardableResult
    private func run() -> Bool {
        guard !isRunning else { return true }

        let token = Self.makeToken()
        let engine = MCPEngine(token: token, provider: provider,
                               approvalTimeout: approvalTimeout, onWriteApproval: onWriteApproval)
        let handler: @Sendable (Data) async -> Data = { data in await engine.handle(data) }
        let listener = MCPLoopbackListener(handler: handler)
        let port = listener.start()

        self.engine = engine
        self.listener = listener
        self.token = token
        self.port = port
        self.isRunning = true
        if let port {
            statusMessage = "Listening on 127.0.0.1:\(port)."
        } else {
            statusMessage = "Could not open a loopback port."
            stop()
        }
        return port != nil
    }

    func stop() {
        listener?.stop()
        stdio?.stop()
        listener = nil
        stdio = nil
        engine = nil
        token = nil
        port = nil
        isRunning = false
        isStdioSession = false
    }

    /// The launch-time opt-in for a client driving the app over pipes:
    /// `--mcp-stdio` in argv or `DROPPY_MCP_STDIO=1` in the environment. Pure
    /// so the gate is testable; AppDelegate checks it once, at launch only.
    nonisolated static func stdioRequested(arguments: [String], environment: [String: String]) -> Bool {
        arguments.contains("--mcp-stdio") || environment["DROPPY_MCP_STDIO"] == "1"
    }

    /// An explicit stdio launch is its own opt-in: the server runs for this
    /// session even while the Settings switch is off — nothing is written to
    /// preferences — and stdin/stdout join the same engine the loopback
    /// listener uses. Returns false when the engine could not start.
    @discardableResult
    func startStdioSession(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) -> Bool {
        guard run() else { return false }
        let started = startStdio(input: input, output: output)
        isStdioSession = started
        return started
    }

    /// The Integrations pane calls this on appear. Its switch describes the
    /// loopback server only: a stdio client opted in separately at launch and
    /// owns its own session, so merely showing the pane must not stop it.
    /// An explicit switch-off in `onChange` still calls `stop()` directly.
    static func shouldStopOnPaneAppear(enabled: Bool, hasStdioSession: Bool) -> Bool {
        !enabled && !hasStdioSession
    }

    /// Attaches an extra stdio transport to the same engine. Used only by a
    /// client that launches the app with pipes; normal launches never call it.
    @discardableResult
    func startStdio(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) -> Bool {
        guard isRunning, let engine else { return false }
        stdio?.stop()
        let transport = MCPStdioTransport(input: input, output: output) { data in await engine.handle(data) }
        transport.start()
        stdio = transport
        return true
    }

    private static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            // Still random and per-launch; only used if the system RNG fails.
            return UUID().uuidString + UUID().uuidString
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

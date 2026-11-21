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
    @Published private(set) var token: String?
    @Published private(set) var port: UInt16?
    @Published private(set) var statusMessage: String?

    /// The lead sets this to show a notch approval card. Nil means every write
    /// is denied; nothing changes on disk without an explicit `true`.
    var onWriteApproval: MCPWriteApproval?
    var approvalTimeout: TimeInterval = 30

    private let provider: any MCPToolProviding
    private let defaults: UserDefaults
    private var engine: MCPEngine?
    private var listener: MCPLoopbackListener?
    private var stdio: MCPStdioTransport?

    init(provider: (any MCPToolProviding)? = nil, defaults: UserDefaults = .droppy) {
        self.provider = provider ?? DefaultMCPToolProvider()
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
    }

    /// Attaches an extra stdio transport to the same engine. Used only by a
    /// client that launches the app with pipes; normal launches never call it.
    @discardableResult
    func startStdio(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) -> Bool {
        guard isRunning, let engine else { return false }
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

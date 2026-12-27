import Foundation
import os

// The NotchAgent wire format: one JSON object per line over the Unix socket at
// `/tmp/notchagent.sock`. A hook connects, sends one line, reads one line back
// and disconnects. Keys are snake_case so `bin/agent-hook` (Python stdlib)
// writes them without a schema. See docs/agent-hook.md.

/// Which tool an agent is. Only Claude Code and Codex can be approved and
/// steered; the rest are watched.
enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, gemini, cursor, copilot, opencode, antigravity, devin, other

    var canSteer: Bool { self == .claude || self == .codex }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        case .cursor: "Cursor"
        case .copilot: "Copilot"
        case .opencode: "OpenCode"
        case .antigravity: "Antigravity"
        case .devin: "Devin"
        case .other: "Agent"
        }
    }

    /// Short name used inside sentences: "Codex wants to run…".
    var shortName: String {
        switch self {
        case .claude: "Claude"
        default: displayName
        }
    }

    init(lenient raw: String?) {
        self = raw.flatMap { AgentKind(rawValue: $0.lowercased()) } ?? .other
    }

    /// The monitor's tool for this hook kind, when the monitor knows it.
    /// Display names are for sentences and do not all equal the tool's raw
    /// value ("Cursor" vs "Cursor Agent"), so hand-off filters map through
    /// this, not through `displayName`.
    var sessionTool: AgentSession.Tool? {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .gemini: .gemini
        case .cursor: .cursor
        case .copilot: .copilot
        case .opencode: .opencode
        case .antigravity: .antigravity
        case .devin: .devin
        case .other: nil
        }
    }
}

/// What an agent is doing, as its hook reports it.
enum AgentWireState: String, Codable, Sendable {
    case running
    case idle
    case waitingApproval = "waiting_approval"
    case done
    case errored
}

/// A session saying hello (Claude's SessionStart, or the first event seen).
struct AgentRegistration: Codable, Equatable, Sendable {
    var agentId: String
    var agentType: AgentKind
    var repoPath: String
    var pid: Int32?
    var transcriptPath: String?
}

/// A non-blocking report: a prompt, a finished tool call, a stop.
struct AgentTelemetry: Codable, Equatable, Sendable {
    var agentId: String
    var agentType: AgentKind
    var repoPath: String
    var state: AgentWireState
    /// The hook event that produced it, e.g. "PostToolUse".
    var event: String?
    var tool: String?
    /// A shell command, or a one-line description of the tool call.
    var command: String?
    /// The prompt, on UserPromptSubmit.
    var prompt: String?
    /// Absolute paths the tool call read or wrote.
    var files: [String]?
    var exitCode: Int?
    var failed: Bool?
    /// Short hash from `git commit` output, when the hook saw one.
    var commitHash: String?
    var pid: Int32?
    /// False when this event can't carry an instruction back (a repeated Stop,
    /// SessionEnd), so a queued steer waits for the next one.
    var acceptsSteer: Bool?
}

/// A tool call that needs a person. The hook blocks until a decision comes back.
struct ApprovalRequest: Codable, Equatable, Sendable {
    var requestId: String
    var agentId: String
    var agentType: AgentKind
    var repoPath: String
    var tool: String
    var command: String
    var state: AgentWireState = .waitingApproval
    var event: String?
    var pid: Int32?
}

struct ApprovalDecision: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case allow
        case alwaysAllow = "always_allow"
        case deny
        /// Leave it to the agent's own prompt in the terminal.
        case ask
    }

    var requestId: String
    var decision: Kind
    /// On deny, the steer text. The agent reads it as the reason.
    var message: String?
}

/// An instruction for a running agent, delivered at its next hook event.
struct SteerCommand: Codable, Equatable, Sendable {
    var id: String
    var agentId: String
    var text: String
}

/// The reply to a registration or telemetry line; carries a queued steer.
struct AgentAck: Codable, Equatable, Sendable {
    var steer: SteerCommand?
}

enum AgentMessage: Equatable, Sendable {
    case register(AgentRegistration)
    case telemetry(AgentTelemetry)
    case approvalRequest(ApprovalRequest)
    case approvalDecision(ApprovalDecision)
    case steer(SteerCommand)
    case ack(AgentAck)

    /// The repository a message is about, when it names one.
    var repoPath: String? {
        switch self {
        case .register(let value): value.repoPath
        case .telemetry(let value): value.repoPath
        case .approvalRequest(let value): value.repoPath
        default: nil
        }
    }

    var typeName: String {
        switch self {
        case .register: "register"
        case .telemetry: "telemetry"
        case .approvalRequest: "approval_request"
        case .approvalDecision: "approval_decision"
        case .steer: "steer"
        case .ack: "ack"
        }
    }
}

/// Encodes and decodes single lines. The `type` key sits beside the payload's
/// own keys, so a line reads `{"type":"telemetry","agent_id":…}`.
enum AgentWire {
    /// Longer lines are refused rather than buffered.
    static let maxLineBytes = 256 * 1024

    private struct Envelope: Decodable { let type: String }

    private static let decoderLock: OSAllocatedUnfairLock<UncheckedSendableBox<JSONDecoder>> = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return OSAllocatedUnfairLock(initialState: UncheckedSendableBox(decoder))
    }()

    private static let encoderLock: OSAllocatedUnfairLock<UncheckedSendableBox<JSONEncoder>> = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return OSAllocatedUnfairLock(initialState: UncheckedSendableBox(encoder))
    }()

    static func decode(_ line: Data) -> AgentMessage? {
        guard !line.isEmpty, line.count <= maxLineBytes else { return nil }
        return decoderLock.withLock { box in
            let decoder = box.value
            guard let type = try? decoder.decode(Envelope.self, from: line).type else { return nil }
            switch type {
            case "register": return (try? decoder.decode(AgentRegistration.self, from: line)).map(AgentMessage.register)
            case "telemetry": return (try? decoder.decode(AgentTelemetry.self, from: line)).map(AgentMessage.telemetry)
            case "approval_request": return (try? decoder.decode(ApprovalRequest.self, from: line)).map(AgentMessage.approvalRequest)
            case "approval_decision": return (try? decoder.decode(ApprovalDecision.self, from: line)).map(AgentMessage.approvalDecision)
            case "steer": return (try? decoder.decode(SteerCommand.self, from: line)).map(AgentMessage.steer)
            case "ack": return (try? decoder.decode(AgentAck.self, from: line)).map(AgentMessage.ack)
            default: return nil
            }
        }
    }

    /// One line, newline included.
    static func encode(_ message: AgentMessage) -> Data {
        let payload: Data? = encoderLock.withLock { box in
            let encoder = box.value
            switch message {
            case .register(let value): return try? encoder.encode(value)
            case .telemetry(let value): return try? encoder.encode(value)
            case .approvalRequest(let value): return try? encoder.encode(value)
            case .approvalDecision(let value): return try? encoder.encode(value)
            case .steer(let value): return try? encoder.encode(value)
            case .ack(let value): return try? encoder.encode(value)
            }
        }
        guard let payload,
              var object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { return Data("{}\n".utf8) }
        object["type"] = message.typeName
        var line = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        line.append(UInt8(ascii: "\n"))
        return line
    }
}

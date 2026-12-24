import Foundation
import os

/// A one-shot bridge between the notch's approval card and an async write.
/// The first answer wins; an unanswered card resolves `false` at the timeout.
private final class OneShotApproval: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<Bool, Never>?
        var resolved: Bool?
        var timeoutTask: Task<Void, Never>?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func wait() async -> Bool {
        let value = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let prior = state.withLock { state -> Bool? in
                if let resolved = state.resolved { return resolved }
                state.continuation = continuation
                return nil
            }
            if let prior { continuation.resume(returning: prior) }
        }
        return value
    }

    func resolve(_ approved: Bool) {
        let (pending, timeoutTask) = state.withLock { state -> (CheckedContinuation<Bool, Never>?, Task<Void, Never>?) in
            guard state.resolved == nil else { return (nil, nil) }
            state.resolved = approved
            // A callback may answer before wait() installs its continuation.
            // Remember the answer either way so an early "yes" is not lost.
            let pending = state.continuation
            let timeoutTask = state.timeoutTask
            state.continuation = nil
            state.timeoutTask = nil
            return (pending, timeoutTask)
        }
        timeoutTask?.cancel()
        pending?.resume(returning: approved)
    }

    /// Starts the deadline after `wait` has installed its continuation. Keeping
    /// it here avoids capturing an actor in a nonisolated continuation body.
    func startTimeout(_ timeout: TimeInterval) {
        let safeSeconds = timeout.isFinite ? min(max(0, timeout), 86_400) : 30
        let task = Task { [weak self] in
            let nanos = UInt64(safeSeconds * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: nanos)
            } catch {
                return
            }
            self?.resolve(false)
        }
        let shouldCancel = state.withLock { state -> Bool in
            if state.resolved != nil { return true }
            state.timeoutTask?.cancel()
            state.timeoutTask = task
            return false
        }
        if shouldCancel { task.cancel() }
    }
}

/// Transport-independent request handling. An actor so both the socket reader
/// and the stdio reader can call it from any thread without actor hops in the
/// transport layer. All tool work happens on the main actor inside `perform`.
actor MCPEngine {
    private let token: String
    private let provider: any MCPToolProviding
    private var onWriteApproval: MCPWriteApproval?
    private var approvalTimeout: TimeInterval = 30

    init(token: String, provider: any MCPToolProviding,
         approvalTimeout: TimeInterval = 30, onWriteApproval: MCPWriteApproval? = nil) {
        self.token = token
        self.provider = provider
        self.approvalTimeout = approvalTimeout
        self.onWriteApproval = onWriteApproval
    }

    func configureApproval(timeout: TimeInterval = 30, _ callback: MCPWriteApproval?) {
        approvalTimeout = timeout
        onWriteApproval = callback
    }

    func handle(_ data: Data) async -> Data {
        var requestID: Int?
        do {
            let request = try MCPProtocol.decodeRequest(data)
            requestID = request.id
            guard MCPProtocol.constantTimeEqual(request.token, token) else {
                return MCPProtocol.encodeError(id: request.id, code: -32_001, message: "Unauthorized token.")
            }

            switch request.method {
            case "initialize":
                return MCPProtocol.encodeResult(id: request.id, result: [
                    "protocolVersion": "2024-11-05",
                    "serverInfo": ["name": "droppy-local", "version": "1.0.0"],
                    "capabilities": ["tools": ["listChanged": false]],
                ])

            case "tools/list":
                return MCPProtocol.encodeResult(id: request.id, result: MCPToolRegistry.listPayload.payload)

            case "tools/call":
                let call = try MCPProtocol.parseToolCall(request.params)
                guard let tool = MCPToolRegistry.tool(named: call.name) else {
                    return MCPProtocol.encodeResult(id: request.id,
                                                    result: MCPToolResult.failure("Unknown tool: \(call.name)").payload)
                }
                if !tool.readOnly {
                    let approved = await requestApproval()
                    guard approved else {
                        return MCPProtocol.encodeResult(
                            id: request.id,
                            result: MCPToolResult.failure("Write approval was denied or timed out.").payload)
                    }
                }
                let result = try await provider.perform(name: call.name, arguments: call.arguments)
                return MCPProtocol.encodeResult(id: request.id, result: result.payload)

            default:
                return MCPProtocol.encodeError(id: request.id, code: -32_601, message: "Unknown method.")
            }
        } catch let error as MCPProtocolError {
            return MCPProtocol.encodeError(id: requestID, code: -32_600, message: Self.message(for: error))
        } catch {
            return MCPProtocol.encodeError(id: requestID, code: -32_600, message: "Invalid request.")
        }
    }

    private func requestApproval() async -> Bool {
        guard let onWriteApproval else { return false }
        let gate = OneShotApproval()
        await MainActor.run {
            onWriteApproval { approved in gate.resolve(approved) }
        }
        gate.startTimeout(approvalTimeout)
        return await gate.wait()
    }

    private static func message(for error: MCPProtocolError) -> String {
        switch error {
        case .tooLarge: "Request is too large."
        case .malformedJSON, .notObject: "Request is not a JSON object."
        case .invalidVersion: "Unsupported jsonrpc version."
        case .invalidID: "Request id must be an integer."
        case .invalidMethod: "Unknown method."
        case .missingToken: "A token is required."
        case .unexpectedTopLevelKey(let key): "Unexpected field: \(key)."
        case .invalidParams(let detail): "Invalid params: \(detail)."
        }
    }
}

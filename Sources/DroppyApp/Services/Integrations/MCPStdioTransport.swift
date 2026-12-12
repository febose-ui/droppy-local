import Foundation

/// Newline-delimited JSON over stdin/stdout, for an MCP client that launches the
/// app with pipes. The GUI app never turns this on by itself; `MCPServer` starts
/// it only when asked. Replies are one JSON line per request line; requests run
/// concurrently, so every reply goes through `writeQueue` — one write at a time
/// keeps two large replies from interleaving bytes on the same pipe. Writes go
/// to the descriptor itself: `FileHandle.write` can silently return after a
/// short write on a busy pipe, and a truncated reply is worse than a late one.
final class MCPStdioTransport: @unchecked Sendable {
    private let handler: @Sendable (Data) async -> Data
    private let input: FileHandle
    private let output: FileHandle
    private let queue = DispatchQueue(label: "droppy.mcp.stdio", qos: .utility)
    private let writeQueue = DispatchQueue(label: "droppy.mcp.stdio.write", qos: .utility)
    private let lock = NSLock()
    private var active = false
    /// Writes that threw on the output handle — kept for tests, since a
    /// dropped reply is otherwise invisible.
    private(set) var writeErrors = 0
    /// Replies fully written to the output handle.
    private(set) var writesCompleted = 0

    init(input: FileHandle = .standardInput,
         output: FileHandle = .standardOutput,
         handler: @escaping @Sendable (Data) async -> Data) {
        self.input = input
        self.output = output
        self.handler = handler
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { return }
        active = true
        queue.async { [weak self] in self?.readLoop() }
    }

    func stop() {
        lock.lock()
        active = false
        lock.unlock()
    }

    private func readLoop() {
        var line = Data()
        while isActive {
            let chunk: Data
            do {
                chunk = try input.read(upToCount: 1) ?? Data()
            } catch {
                break
            }
            if chunk.isEmpty { break }
            if chunk[0] == 0x0A {
                let request = line
                line = Data()
                if !request.isEmpty {
                    let handler = self.handler
                    let output = self.output
                    let writeQueue = self.writeQueue
                    let lock = self.lock
                    Task.detached(priority: .utility) {
                        var reply = await handler(request)
                        reply.append(0x0A)
                        writeQueue.async { [reply] in
                            do {
                                try MCPStdioTransport.writeAll(reply, to: output)
                                lock.lock(); defer { lock.unlock() }
                                self.writesCompleted += 1
                            } catch {
                                lock.lock(); defer { lock.unlock() }
                                self.writeErrors += 1
                            }
                        }
                    }
                }
            } else {
                line.append(chunk)
                if line.count > MCPProtocol.maxRequestBytes { line = Data() }
            }
        }
    }

    private var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    /// `write(2)` until every byte is accepted — on a blocking descriptor a
    /// short write only happens before a signal error, and `FileHandle`'s own
    /// `write` reports no byte count, so the loop lives here.
    static func writeAll(_ data: Data, to handle: FileHandle) throws {
        try data.withUnsafeBytes { buffer in
            var written = 0
            while written < buffer.count {
                let sent = Darwin.write(handle.fileDescriptor,
                                        buffer.baseAddress! + written,
                                        buffer.count - written)
                guard sent > 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                written += sent
            }
        }
    }
}

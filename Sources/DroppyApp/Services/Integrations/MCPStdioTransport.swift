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
    private var writeEpoch: UInt64 = 0
    private var requestTasks: [UUID: Task<Void, Never>] = [:]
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
        writeEpoch &+= 1
        let tasks = Array(requestTasks.values)
        lock.unlock()
        for task in tasks { task.cancel() }
    }

    var activeRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requestTasks.count
    }

    private func finishRequest(_ id: UUID) {
        lock.lock()
        requestTasks.removeValue(forKey: id)
        lock.unlock()
    }

    private func readLoop() {
        var line = Data()
        var droppingOversizedLine = false
        while isActive {
            let chunk: Data
            do {
                chunk = try input.read(upToCount: 1) ?? Data()
            } catch {
                break
            }
            if chunk.isEmpty { break }
            if chunk[0] == 0x0A {
                if droppingOversizedLine {
                    droppingOversizedLine = false
                    line = Data()
                    continue
                }
                let request = line
                line = Data()
                if !request.isEmpty {
                    let handler = self.handler
                    let output = self.output
                    let writeQueue = self.writeQueue
                    let requestID = UUID()
                    lock.lock()
                    let epoch = writeEpoch
                    // As in the loopback listener, insertion happens before the
                    // task can remove itself: the task's finish path needs this
                    // same lock, so no completed handle is left behind.
                    let task = Task(priority: .utility) { [weak self] in
                        guard let self else { return }
                        defer { self.finishRequest(requestID) }
                        var reply = await handler(request)
                        guard !Task.isCancelled else { return }
                        reply.append(0x0A)
                        writeQueue.async { [weak self, reply, epoch] in
                            guard let self else { return }
                            self.lock.lock()
                            let canWrite = self.active && self.writeEpoch == epoch
                            self.lock.unlock()
                            guard canWrite else { return }
                            do {
                                try MCPStdioTransport.writeAll(reply, to: output)
                                self.lock.lock(); defer { self.lock.unlock() }
                                self.writesCompleted += 1
                            } catch {
                                self.lock.lock(); defer { self.lock.unlock() }
                                self.writeErrors += 1
                            }
                        }
                    }
                    requestTasks[requestID] = task
                    lock.unlock()
                }
            } else if !droppingOversizedLine {
                line.append(chunk)
                if line.count > MCPProtocol.maxRequestBytes {
                    line = Data()
                    droppingOversizedLine = true
                }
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
            guard let base = buffer.baseAddress else { return }
            var written = 0
            while written < buffer.count {
                let sent = Darwin.write(handle.fileDescriptor,
                                        base + written,
                                        buffer.count - written)
                if sent > 0 {
                    written += sent
                } else if sent < 0 && errno == EINTR {
                    continue
                } else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }
}

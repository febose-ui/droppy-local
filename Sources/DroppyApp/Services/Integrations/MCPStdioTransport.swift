import Foundation

/// Newline-delimited JSON over stdin/stdout, for an MCP client that launches the
/// app with pipes. The GUI app never turns this on by itself; `MCPServer` starts
/// it only when asked. Replies are one JSON line per request line.
final class MCPStdioTransport: @unchecked Sendable {
    private let handler: @Sendable (Data) async -> Data
    private let input: FileHandle
    private let output: FileHandle
    private let queue = DispatchQueue(label: "droppy.mcp.stdio", qos: .utility)
    private let lock = NSLock()
    private var active = false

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
                    Task.detached(priority: .utility) {
                        var reply = await handler(request)
                        reply.append(0x0A)
                        try? output.write(contentsOf: reply)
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
}

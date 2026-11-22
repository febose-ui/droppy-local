import Darwin
import Foundation

/// A tiny loopback-only JSON-lines listener. It binds 127.0.0.1 on an ephemeral
/// port, never another interface, and requires the per-launch token inside every
/// request. The handler forwards to the transport-independent `MCPEngine`.
final class MCPLoopbackListener: @unchecked Sendable {
    private let handler: @Sendable (Data) async -> Data
    private let queue = DispatchQueue(label: "droppy.mcp.loopback", qos: .utility)
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private var bound: UInt16?
    private var clients = 0
    private let maxClients = 8

    init(handler: @escaping @Sendable (Data) async -> Data) {
        self.handler = handler
    }

    @discardableResult
    func start() -> UInt16? {
        lock.lock()
        defer { lock.unlock() }
        if let bound { return bound }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var reuse: Int32 = 1
        _ = withUnsafePointer(to: &reuse) {
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, $0, socklen_t(MemoryLayout<Int32>.size))
        }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0 // ephemeral

        let boundOK = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard boundOK, listen(fd, 16) == 0 else {
            Darwin.close(fd)
            return nil
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        var actual = address
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        let port = UInt16(bigEndian: actual.sin_port)

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        reader.setEventHandler { [weak self] in self?.acceptClients(fd) }
        reader.setCancelHandler { Darwin.close(fd) }
        reader.resume()

        listenFD = fd
        source = reader
        bound = port
        return port
    }

    func port() -> UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return bound
    }

    func stop() {
        lock.lock()
        source?.cancel()
        source = nil
        listenFD = -1
        bound = nil
        lock.unlock()
    }

    private func decrementClients() {
        lock.lock()
        clients -= 1
        lock.unlock()
    }

    private func acceptClients(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            lock.lock()
            if clients >= maxClients {
                lock.unlock()
                Darwin.close(client)
                continue
            }
            clients += 1
            lock.unlock()
            Task.detached(priority: .utility) { [self, handler] in
                await serve(client, using: handler)
                decrementClients()
            }
        }
    }

    private func serve(_ client: Int32, using handler: @Sendable (Data) async -> Data) async {
        defer { Darwin.close(client) }
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while request.count <= MCPProtocol.maxRequestBytes {
            let count = buffer.withUnsafeMutableBytes { read(client, $0.baseAddress, $0.count) }
            if count > 0 {
                request.append(contentsOf: buffer[0..<count])
                if request.contains(0x0A) { break }
            } else if count == 0 {
                break
            } else if errno != EINTR {
                break
            }
        }
        guard !request.isEmpty else { return }
        if let newline = request.firstIndex(of: 0x0A) { request = Data(request[..<newline]) }

        var response = await handler(request)
        response.append(0x0A)
        response.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let written = write(client, base.advanced(by: sent), raw.count - sent)
                if written > 0 { sent += written }
                else if written < 0 && errno == EINTR { continue }
                else { break }
            }
        }
    }
}

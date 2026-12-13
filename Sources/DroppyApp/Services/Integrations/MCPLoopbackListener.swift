import Darwin
import Foundation
import os

/// A tiny loopback-only JSON-lines listener. It binds 127.0.0.1 on an ephemeral
/// port, never another interface, and requires the per-launch token inside every
/// request. The handler forwards to the transport-independent `MCPEngine`.
final class MCPLoopbackListener: Sendable {
    private struct State: Sendable {
        var listenFD: Int32 = -1
        var source: DispatchSourceRead?
        var bound: UInt16?
        var clients = 0
    }
    private let handler: @Sendable (Data) async -> Data
    private let queue = DispatchQueue(label: "droppy.mcp.loopback", qos: .utility)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let maxClients = 8

    init(handler: @escaping @Sendable (Data) async -> Data) {
        self.handler = handler
    }

    @discardableResult
    func start() -> UInt16? {
        state.withLock { state in
        if let bound = state.bound { return bound }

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

        state.listenFD = fd
        state.source = reader
        state.bound = port
        return port
        }
    }

    func port() -> UInt16? {
        state.withLock { $0.bound }
    }

    func stop() {
        state.withLock { state in
            state.source?.cancel()
            state.source = nil
            state.listenFD = -1
            state.bound = nil
        }
    }

    private func decrementClients() {
        state.withLock { $0.clients -= 1 }
    }

    private func acceptClients(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            let accepted = state.withLock { state -> Bool in
                guard state.clients < maxClients else { return false }
                state.clients += 1
                return true
            }
            guard accepted else {
                Darwin.close(client)
                continue
            }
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

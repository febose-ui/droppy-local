import Darwin
import Foundation

/// One hook's connection. The reply may come much later (an approval waits for
/// a person), so it is held until `reply` or until the hook hangs up.
final class AgentConnection: @unchecked Sendable {
    let id = UUID()
    private let fd: Int32
    private let queue: DispatchQueue
    private var readSource: DispatchSourceRead?
    private var buffer = Data()
    private var finished = false
    private var gotLine = false
    private let onLine: @Sendable (AgentConnection, Data) -> Void
    private let onClosed: @Sendable (AgentConnection, _ replied: Bool) -> Void
    private var replied = false

    init(fd: Int32, queue: DispatchQueue,
         onLine: @escaping @Sendable (AgentConnection, Data) -> Void,
         onClosed: @escaping @Sendable (AgentConnection, Bool) -> Void) {
        self.fd = fd
        self.queue = queue
        self.onLine = onLine
        self.onClosed = onClosed
    }

    /// Call on `queue`.
    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.setCancelHandler { [fd] in Darwin.close(fd) }
        readSource = source
        source.resume()
    }

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(fd, &chunk, chunk.count)
        if count > 0 {
            guard !gotLine else { return } // One request per connection; ignore the rest.
            buffer.append(contentsOf: chunk[0..<count])
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                gotLine = true
                let length = buffer.distance(from: buffer.startIndex, to: newline)
                guard length <= AgentWire.maxLineBytes else {
                    buffer.removeAll()
                    finish()
                    return
                }
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeAll()
                onLine(self, Data(line))
            } else if buffer.count > AgentWire.maxLineBytes {
                buffer.removeAll()
                finish()
            }
        } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
            // The hook hung up: it timed out, or the agent was stopped.
            finish()
        }
    }

    /// Sends one line and closes. Safe from any thread; only the first reply counts.
    func reply(_ message: AgentMessage) {
        queue.async { [self] in
            guard !finished, !replied else { return }
            replied = true
            let data = AgentWire.encode(message)
            let maxEagainRetries = 200
            data.withUnsafeBytes { raw in
                guard let baseAddress = raw.baseAddress else { return }
                var offset = 0
                var eagainRetries = 0
                while offset < raw.count {
                    let written = write(fd, baseAddress + offset, raw.count - offset)
                    if written > 0 { offset += written; eagainRetries = 0; continue }
                    if written < 0, errno == EINTR { continue }
                    if written < 0, errno == EAGAIN, eagainRetries < maxEagainRetries {
                        eagainRetries += 1
                        usleep(1000)
                        continue
                    }
                    break
                }
            }
            finish()
        }
    }

    /// Closes without an answer, so the hook falls back to the agent's own prompt.
    func close() { queue.async { [self] in finish() } }

    private func finish() {
        guard !finished else { return }
        finished = true
        readSource?.cancel()
        readSource = nil
        onClosed(self, replied)
    }
}

/// Listens on a Unix domain socket for `bin/agent-hook`. Only this user can
/// connect: the socket is 0600 and each peer's uid is checked. Everything the
/// app learns reaches the main actor through `onMain`.
final class AgentIPCServer: @unchecked Sendable {
    static let defaultPath = "/tmp/notchagent.sock"
    static let maxConnections = 64

    enum Failure: Error, Equatable {
        case pathTooLong
        case inUse
        case unsafePath
        case system(String)
    }

    typealias Handler = @MainActor @Sendable (AgentMessage, AgentConnection) -> Void
    typealias Disconnect = @MainActor @Sendable (AgentConnection) -> Void

    let path: String
    private let queue = DispatchQueue(label: "local.febose.droppy.notchagent", qos: .userInitiated)
    private let handler: Handler
    private let onDisconnect: Disconnect
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [UUID: AgentConnection] = [:]

    init(path: String = AgentIPCServer.defaultPath,
         handler: @escaping Handler,
         onDisconnect: @escaping Disconnect = { _ in }) {
        self.path = path
        self.handler = handler
        self.onDisconnect = onDisconnect
    }

    deinit {
        guard listenFD >= 0 else { return }
        acceptSource?.cancel()
        acceptSource = nil
        listenFD = -1
        for connection in connections.values { connection.close() }
        var info = stat()
        if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() { unlink(path) }
    }

    var isListening: Bool { queue.sync { listenFD >= 0 } }

    func start() throws {
        try queue.sync {
            guard listenFD < 0 else { return }
            try prepareSocketPath()
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Failure.system("socket: \(errno)") }
            var address = try Self.address(for: path)
            // Created owner-only from the start, then made sure of with chmod.
            let oldMask = umask(0o177)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            umask(oldMask)
            guard bound == 0 else { Darwin.close(fd); throw Failure.system("bind: \(errno)") }
            guard chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
                Darwin.close(fd); unlink(path); throw Failure.system("listen: \(errno)")
            }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            listenFD = fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptPending() }
            source.setCancelHandler { Darwin.close(fd) }
            acceptSource = source
            source.resume()
        }
    }

    func stop() {
        queue.sync {
            guard listenFD >= 0 else { return }
            acceptSource?.cancel()
            acceptSource = nil
            listenFD = -1
            for connection in connections.values { connection.close() }
            // Remove only our own socket file.
            var info = stat()
            if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() { unlink(path) }
        }
    }

    /// A socket file left by a crashed run is removed; one that answers belongs
    /// to a running copy and is left alone. Anything else at the path (a
    /// symlink, a plain file, another user's socket) is never touched.
    private func prepareSocketPath() throws {
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else { throw Failure.pathTooLong }
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else { throw Failure.unsafePath }
        if Self.answers(path) { throw Failure.inUse }
        unlink(path)
    }

    static func answers(_ path: String) -> Bool {
        guard var address = try? address(for: path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }

    static func address(for path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw Failure.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    private func acceptPending() {
        while true {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            var uid: uid_t = 0, gid: gid_t = 0
            guard connections.count < Self.maxConnections,
                  getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { Darwin.close(fd); continue }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            let handler = self.handler
            let onDisconnect = self.onDisconnect
            let connection = AgentConnection(fd: fd, queue: queue, onLine: { connection, line in
                guard let message = AgentWire.decode(line) else { connection.close(); return }
                onMain { handler(message, connection) }
            }, onClosed: { [weak self] connection, replied in
                self?.connections[connection.id] = nil
                if !replied { onMain { onDisconnect(connection) } }
            })
            connections[connection.id] = connection
            connection.start()
        }
    }
}

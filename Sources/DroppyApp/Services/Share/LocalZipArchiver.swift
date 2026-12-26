import Foundation
import os

/// A small local zip helper.
///
/// Minimal wrapper around `/usr/bin/zip` for local Share links: no clipboard,
/// no sharing, no network. The caller supplies a unique destination, so an
/// existing file is never overwritten.
enum LocalZipArchiver {
    enum Failure: LocalizedError, Sendable {
        case emptySelection
        case commandFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptySelection: "Nothing to zip."
            case .commandFailed(let detail):
                detail.isEmpty ? "Couldn’t make the zip." : detail
            }
        }
    }

    private struct ProcessCancelState: Sendable {
        var cancelled = false
        var launched = false
        var process: UncheckedSendableBox<Process>?
    }

    private static func readBoundedStderr(_ handle: FileHandle, limit: Int = 64 * 1024) -> Data {
        var collected = Data()
        collected.reserveCapacity(min(limit, 4096))
        while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
            if collected.count < limit {
                collected.append(chunk.prefix(limit - collected.count))
            }
        }
        return collected
    }

    /// Zips `urls` into `destination`, off the caller's actor. Symlinks are
    /// stored as symlinks (`-y`) and folders are walked recursively (`-r`).
    static func createArchive(for urls: [URL], at destination: URL) async throws {
        guard !urls.isEmpty else { throw Failure.emptySelection }
        try Task.checkCancellation()
        let paths = urls.map(\.path)
        let state = OSAllocatedUnfairLock(initialState: ProcessCancelState())
        do {
            try await withTaskCancellationHandler {
                try await StructuredOffMain.immediate(priority: .utility) {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                    process.arguments = ["-q", "-y", "-r", destination.path] + paths
                    let errorPipe = Pipe()
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = errorPipe
                    let shouldStart = state.withLock { current -> Bool in
                        guard !current.cancelled else { return false }
                        current.process = UncheckedSendableBox(process)
                        return true
                    }
                    guard shouldStart else {
                        try? errorPipe.fileHandleForReading.close()
                        try? errorPipe.fileHandleForWriting.close()
                        throw CancellationError()
                    }
                    defer {
                        state.withLock { $0.process = nil }
                        try? errorPipe.fileHandleForReading.close()
                    }
                    do {
                        try process.run()
                    } catch {
                        try? errorPipe.fileHandleForWriting.close()
                        throw error
                    }
                    try? errorPipe.fileHandleForWriting.close()
                    let terminateNow = state.withLock { current -> Bool in
                        current.launched = true
                        return current.cancelled
                    }
                    if terminateNow, process.isRunning {
                        process.terminate()
                    }
                    // Read bounded stderr to EOF before waiting so zip never deadlocks on a full pipe.
                    let data = readBoundedStderr(errorPipe.fileHandleForReading)
                    process.waitUntilExit()
                    if Task.isCancelled || state.withLock({ $0.cancelled }) {
                        throw CancellationError()
                    }
                    guard process.terminationStatus == 0 else {
                        let detail = String(data: data, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        throw Failure.commandFailed(detail)
                    }
                }
            } onCancel: {
                let proc = state.withLock { current -> UncheckedSendableBox<Process>? in
                    current.cancelled = true
                    return current.launched ? current.process : nil
                }
                if let proc, proc.value.isRunning {
                    proc.value.terminate()
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

import Foundation

/// A small local zip helper.
///
/// `Services/Transform/ArchiveService.swift` is not part of this checkout, so
/// this area owns its own minimal wrapper around `/usr/bin/zip`. It is a pure
/// archiver: no clipboard, no sharing, no network. The caller supplies a unique
/// destination, so an existing file is never overwritten.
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

    /// Zips `urls` into `destination`, off the caller's actor. Symlinks are
    /// stored as symlinks (`-y`) and folders are walked recursively (`-r`).
    static func createArchive(for urls: [URL], at destination: URL) async throws {
        guard !urls.isEmpty else { throw Failure.emptySelection }
        let paths = urls.map(\.path)
        try await StructuredOffMain.immediate(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = ["-q", "-y", "-r", destination.path] + paths
            let errorPipe = Pipe()
            process.standardError = errorPipe
            try process.run()
            // Read to EOF before waiting: zip closes stderr when it exits, so
            // this can't deadlock and we still get the real failure text.
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let detail = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw Failure.commandFailed(detail)
            }
        }
    }
}

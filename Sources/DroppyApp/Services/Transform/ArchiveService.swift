import Foundation
import os

/// Detection and labelling for optional archive tools. 7z and RAR are not
/// shipped with macOS, so those transforms are dimmed with a clear reason
/// instead of being a dead switch.
struct ArchiveTools: Sendable {
    var hasSevenZip: Bool
    var hasRAR: Bool

    var comingLaterReason: String? {
        ArchiveService.toolReason(hasSevenZip: hasSevenZip, hasRAR: hasRAR)
    }

    /// Looks in the usual Homebrew/system locations and on PATH. Cheap enough
    /// to call from the sheet; no process is launched for a directory check.
    static func detect() -> ArchiveTools {
        ArchiveTools(
            hasSevenZip: ArchiveService.findExecutable(anyOf: ["7z", "7za", "7zz"]) != nil,
            hasRAR: ArchiveService.findExecutable(anyOf: ["unrar", "unar"]) != nil
        )
    }
}

/// Zip, unzip and tar through the system tools, always off the main actor.
/// Outputs get fresh names and extractions go into a brand-new folder, so an
/// input is never overwritten.
enum ArchiveService {
    static let zipExecutable = "/usr/bin/zip"
    static let unzipExecutable = "/usr/bin/unzip"
    static let tarExecutable = "/usr/bin/tar"
    static var comingLaterLabel: String { L10n.s("Coming later — install a 7z/RAR tool") }

    /// First executable of `names` found in the standard tool locations or on
    /// PATH, including its full path so it can be run directly.
    static func findExecutable(anyOf names: [String]) -> String? {
        let fileManager = FileManager.default
        let standard = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/opt/local/bin"]
        let directories = standard + (ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":").map(String.init) ?? [])
        for directory in directories {
            for name in names {
                let candidate = "\(directory)/\(name)"
                if fileManager.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    /// Pure: the label shown when no optional extractor is installed.
    static func toolReason(hasSevenZip: Bool, hasRAR: Bool) -> String? {
        (hasSevenZip || hasRAR) ? nil : comingLaterLabel
    }

    // MARK: Pure argument builders

    /// Sources grouped by parent folder, in first-seen order. Archiving runs
    /// from each parent with bare names, so an entry is stored as `a.png`
    /// rather than under the full `Users/…` path it came from.
    ///
    /// Two sources with the same name in different folders would collide as
    /// bare names, so those are stored relative to their shared ancestor.
    static func sourcesByParent(_ sources: [URL]) -> [(parent: URL, names: [String])] {
        guard !sources.isEmpty else { return [] }
        let sources = sources.map(\.standardizedFileURL)
        guard Set(sources.map(\.lastPathComponent)).count == sources.count else {
            var ancestor = sources[0].deletingLastPathComponent().pathComponents
            for source in sources.dropFirst() {
                let parent = source.deletingLastPathComponent().pathComponents
                ancestor = Array(Swift.zip(ancestor, parent).prefix { $0 == $1 }.map(\.0))
            }
            let names = sources.map { "./" + $0.pathComponents.dropFirst(ancestor.count).joined(separator: "/") }
            return [(URL(fileURLWithPath: NSString.path(withComponents: ancestor), isDirectory: true), names)]
        }
        var groups: [(parent: URL, names: [String])] = []
        for source in sources {
            let parent = source.deletingLastPathComponent()
            // "./" keeps a name that starts with "-" from reading as an option.
            let name = "./" + source.lastPathComponent
            if let index = groups.firstIndex(where: { $0.parent.path == parent.path }) {
                groups[index].names.append(name)
            } else {
                groups.append((parent, [name]))
            }
        }
        return groups
    }

    /// Arguments for `zip -r -q -y <dest> <names...>`, run from the names'
    /// folder; symlinks are stored, not followed, and the destination is
    /// always a fresh path.
    static func zipArguments(destination: URL, names: [String]) -> [String] {
        ["-r", "-q", "-y", destination.path] + names
    }

    /// `-n` never overwrites an existing file, so a reused folder is safe.
    static func unzipArguments(archive: URL, destination: URL) -> [String] {
        ["-n", "-q", archive.path, "-d", destination.path]
    }

    static func tarCreateArguments(destination: URL, sources: [URL]) -> [String] {
        ["-cf", destination.path] + sourcesByParent(sources).flatMap { group in
            ["-C", group.parent.path] + group.names
        }
    }

    static func tarExtractArguments(archive: URL, destination: URL) -> [String] {
        ["-xf", archive.path, "-C", destination.path]
    }

    /// unrar takes the destination as a positional argument, but only treats
    /// it as a directory when it ends in a path separator; without one it is
    /// read as a file mask inside the archive and nothing is extracted.
    static func unrarExtractArguments(archive: URL, destination: URL) -> [String] {
        ["x", "-y", archive.path, destination.path + "/"]
    }

    /// The folder an archive is unpacked into. The name comes from the
    /// archive's last path component (without its extension), made unique.
    static func extractDestination(for archive: URL, in folder: URL?) -> URL {
        let parent = folder ?? archive.deletingLastPathComponent()
        let base = archive.deletingPathExtension().lastPathComponent
        return uniqueDirectory(named: base, in: parent)
    }

    /// A directory name that does not exist yet, numbered on collision.
    static func uniqueDirectory(named base: String, in folder: URL) -> URL {
        var candidate = folder.appendingPathComponent(base, isDirectory: true)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number)", isDirectory: true)
            number += 1
        }
        return candidate
    }

    /// A file path that does not exist yet, numbered on collision and
    /// bounded to a writable filesystem component.
    static func uniqueFile(named base: String, extension ext: String, in folder: URL) -> URL {
        TransformOutputNaming.uniqueFile(stem: base, extension: ext, in: folder)
    }

    /// Every source must still be there and readable before an archive is
    /// allowed to claim success. `zip` in particular exits successfully after
    /// omitting one missing member when another member was archived, so this
    /// check is the data-loss boundary.
    static func validateArchiveInputs(_ urls: [URL]) throws {
        for url in urls {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw TransformError.missingInput(url.lastPathComponent)
            }
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw TransformError.unreadableInput(url.lastPathComponent)
            }
        }
    }

    // MARK: Execution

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

    static func run(executable: String, arguments: [String], currentDirectory: URL? = nil) async throws {
        try Task.checkCancellation()
        let state = OSAllocatedUnfairLock(initialState: ProcessCancelState())
        try await withTaskCancellationHandler {
            try await StructuredOffMain.immediate(priority: .userInitiated) {
                guard FileManager.default.isExecutableFile(atPath: executable) else {
                    throw TransformError.notAvailable(comingLaterLabel)
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.currentDirectoryURL = currentDirectory
                let errorPipe = Pipe()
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
                // Drained before waiting: a tool that fills the pipe would
                // otherwise block on its write and never exit.
                let data = readBoundedStderr(errorPipe.fileHandleForReading)
                process.waitUntilExit()
                if Task.isCancelled || state.withLock({ $0.cancelled }) {
                    throw CancellationError()
                }
                guard process.terminationStatus == 0 else {
                    let text = String(data: data, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    throw TransformError.commandFailed(text.isEmpty ? L10n.s("Unknown error") : text)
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
    }

    @discardableResult
    static func zip(_ urls: [URL], folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        guard let first = urls.first else { throw TransformError.unreadable }
        try validateArchiveInputs(urls)
        let parent = folder ?? first.deletingLastPathComponent()
        let output = uniqueFile(named: "Archive", extension: "zip", in: parent)
        do {
            // zip appends to an existing archive, so each folder gets its own run.
            var completed = 0
            progress?(.of(completed, urls.count))
            for group in sourcesByParent(urls) {
                if Task.isCancelled { throw CancellationError() }
                try await run(executable: zipExecutable,
                              arguments: zipArguments(destination: output, names: group.names),
                              currentDirectory: group.parent)
                if Task.isCancelled { throw CancellationError() }
                completed += group.names.count
                progress?(.of(completed, urls.count))
            }
            // zip can exit 0 after omitting a file that vanished while it was
            // working. Never let that partial archive pass as a successful copy.
            try validateArchiveInputs(urls)
            return .single(output)
        } catch {
            try? FileManager.default.removeItem(at: output)
            do {
                try validateArchiveInputs(urls)
            } catch {
                throw error
            }
            throw error
        }
    }

    @discardableResult
    static func tar(_ urls: [URL], folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        guard let first = urls.first else { throw TransformError.unreadable }
        try validateArchiveInputs(urls)
        let parent = folder ?? first.deletingLastPathComponent()
        let output = uniqueFile(named: "Archive", extension: "tar", in: parent)
        do {
            progress?(.started)
            if Task.isCancelled { throw CancellationError() }
            try await run(executable: tarExecutable, arguments: tarCreateArguments(destination: output, sources: urls))
            if Task.isCancelled { throw CancellationError() }
            try validateArchiveInputs(urls)
            progress?(.finished)
            return .single(output)
        } catch {
            try? FileManager.default.removeItem(at: output)
            do {
                try validateArchiveInputs(urls)
            } catch {
                throw error
            }
            throw error
        }
    }

    /// Unpacks a zip into a fresh folder. Returns the folder so the result can
    /// be revealed in Finder.
    @discardableResult
    static func unzip(_ archive: URL, into folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try validateArchiveInputs([archive])
        let destination = extractDestination(for: archive, in: folder)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            progress?(.started)
            try await run(executable: unzipExecutable, arguments: unzipArguments(archive: archive, destination: destination))
            if Task.isCancelled { throw CancellationError() }
            progress?(.finished)
            return .single(destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Extracts a tar into a fresh folder.
    @discardableResult
    static func untar(_ archive: URL, into folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try validateArchiveInputs([archive])
        let destination = extractDestination(for: archive, in: folder)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            progress?(.started)
            try await run(executable: tarExecutable, arguments: tarExtractArguments(archive: archive, destination: destination))
            if Task.isCancelled { throw CancellationError() }
            progress?(.finished)
            return .single(destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Uses whichever optional extractor is installed, into a fresh folder.
    @discardableResult
    static func extract7zRAR(_ archive: URL, into folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        guard let executable = findExecutable(anyOf: ["7z", "7za", "7zz", "unar", "unrar"]) else {
            throw TransformError.notAvailable(comingLaterLabel)
        }
        try validateArchiveInputs([archive])
        let destination = extractDestination(for: archive, in: folder)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let name = (executable as NSString).lastPathComponent
            let arguments: [String]
            if name.hasPrefix("7z") {
                arguments = ["x", "-y", "-o\(destination.path)", archive.path]
            } else if name == "unar" {
                arguments = ["-f", "-d", destination.path, archive.path]
            } else {
                arguments = unrarExtractArguments(archive: archive, destination: destination)
            }
            progress?(.started)
            try await run(executable: executable, arguments: arguments)
            if Task.isCancelled { throw CancellationError() }
            progress?(.finished)
            return .single(destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

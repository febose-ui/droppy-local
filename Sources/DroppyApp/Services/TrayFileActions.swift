import Foundation

/// File operations offered by the floating tray. Everything returns a fresh
/// output path and never overwrites or deletes the user's originals.
enum TrayFileActions {
    static func isZipArchive(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    /// The folder selected files are gathered into. Copies, not moves: a tray
    /// action must never make the original vanish if it is interrupted.
    static func packIntoFolder(_ urls: [URL], named baseName: String = "Droppy Files") throws -> URL {
        guard let first = urls.first else { throw TransformError.unreadable }
        let folder = ArchiveService.uniqueDirectory(named: baseName, in: first.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in urls {
            let destination = uniqueCopyDestination(for: url, in: folder)
            try FileManager.default.copyItem(at: url, to: destination)
        }
        return folder
    }

    static func uniqueCopyDestination(for source: URL, in folder: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = folder.appendingPathComponent(source.lastPathComponent)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            candidate = folder.appendingPathComponent(name)
            number += 1
        }
        return candidate
    }

    static func zip(_ urls: [URL]) async throws -> URL {
        let result = try await ArchiveService.zip(urls, folder: nil)
        guard let output = result.outputs.first else { throw TransformError.exportFailed }
        return output
    }

    /// Unzips every selected zip. Non-zip inputs are skipped by the caller;
    /// an empty selection is reported as unsupported instead of silently succeeding.
    static func unzip(_ urls: [URL]) async throws -> [URL] {
        let archives = urls.filter(isZipArchive)
        guard !archives.isEmpty else { throw TransformError.unsupportedFormat }
        var outputs: [URL] = []
        for archive in archives {
            outputs.append(contentsOf: try await ArchiveService.unzip(archive, into: nil).outputs)
        }
        return outputs
    }
}

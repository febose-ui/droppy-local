import Darwin
import Dispatch
import Foundation

/// Pure rules for deciding when a file in the Downloads folder is a finished
/// download rather than a browser's temporary part. Kept out of the observer
/// so the rules can be tested without a real folder.
enum DownloadFilter {
    static func isSettled(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let lower = name.lowercased()
        // Browsers and macOS hide in-progress downloads behind a dot, a
        // tilde or a part extension. None of these is a landed file.
        if lower.hasPrefix(".") { return false }
        if lower.hasSuffix(".download") || lower.hasSuffix(".crdownload") || lower.hasSuffix(".part") { return false }
        if name.contains("~") { return false }
        return true
    }

    static func newSettledNames(before: Set<String>, after: [String]) -> [String] {
        after.filter { isSettled($0) && !before.contains($0) }.sorted()
    }
}

/// Deterministic binary-unit formatting; no locale-dependent formatter, so a
/// size reads the same in a snapshot and in a test.
enum DownloadSizeFormatter {
    static func string(bytes: Int64) -> String {
        guard bytes >= 1024 else { return "\(bytes) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        let rounded = (value * 10).rounded() / 10
        let number = rounded.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", rounded)
            : String(format: "%.1f", rounded)
        return "\(number) \(units[index])"
    }
}

/// Watches the user's Downloads folder with a DispatchSource on an open file
/// descriptor. All work happens on a private utility queue; a landed file is
/// reported only after its size has been stable across two reads, so a file
/// still being written is not announced.
final class DownloadObserver: @unchecked Sendable {
    typealias OnLanded = (_ name: String, _ size: String, _ destination: String) -> Void

    private let queue = DispatchQueue(label: "droppy.live.downloads", qos: .utility)
    private let onLanded: OnLanded
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var known: Set<String> = []
    private var pending: Set<String> = []

    init(onLanded: @escaping OnLanded) { self.onLanded = onLanded }

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.source?.cancel()
            self.source = nil
            if self.fd >= 0 { close(self.fd) }
            self.fd = -1
        }
    }

    private func startOnQueue() {
        guard source == nil,
              let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        fd = open(folder.path, O_RDONLY)
        guard fd >= 0 else { return }
        known = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend], queue: queue
        )
        source.setEventHandler { [weak self] in self?.scan(folder: folder) }
        source.setCancelHandler { [weak self] in
            guard let self, self.fd >= 0 else { return }
            close(self.fd)
            self.fd = -1
        }
        source.resume()
        self.source = source
    }

    private func scan(folder: URL) {
        guard LiveActivitySettings.enabled(LiveActivityKeys.downloads) else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let landed = DownloadFilter.newSettledNames(before: known, after: names)
        known = Set(names)
        for name in landed where !pending.contains(name) {
            pending.insert(name)
            let file = folder.appendingPathComponent(name)
            let first = fileSize(file)
            queue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.pending.remove(name)
                let settled = self.fileSize(file)
                guard first == settled else { return }
                let size = DownloadSizeFormatter.string(bytes: settled)
                let destination = (folder.path as NSString).abbreviatingWithTildeInPath
                self.onLanded(name, size, destination)
            }
        }
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

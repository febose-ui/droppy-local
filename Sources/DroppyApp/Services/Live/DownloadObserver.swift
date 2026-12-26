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

    /// What a size re-read means for a file that just appeared: announce it
    /// once two reads agree, keep waiting while it grows, and give up after
    /// `maxChecks` so a file that never settles is not polled forever.
    enum SizeCheck: Equatable { case landed, wait, giveUp }
    static let maxChecks = 200

    static func sizeCheck(previous: Int64, current: Int64, checks: Int) -> SizeCheck {
        if previous == current { return .landed }
        return checks >= maxChecks ? .giveUp : .wait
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
    private var known: Set<String> = []
    private var pending: Set<String> = []

    init(onLanded: @escaping OnLanded) { self.onLanded = onLanded }

    deinit {
        source?.cancel()
    }

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            // The cancel handler owns closing the descriptor once libdispatch
            // has finished tearing down the kqueue registration.
            self.source?.cancel()
            self.source = nil
            self.pending.removeAll()
        }
    }

    private func startOnQueue() {
        guard source == nil,
              let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let openedFD = open(folder.path, O_EVTONLY)
        guard openedFD >= 0 else { return }
        known = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: openedFD, eventMask: [.write, .extend], queue: queue
        )
        source.setEventHandler { [weak self] in self?.scan(folder: folder) }
        source.setCancelHandler { close(openedFD) }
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
            awaitSettled(file, name: name, previous: fileSize(file), checks: 1)
        }
    }

    /// Re-reads the size every 0.6s until it stops changing. A single check
    /// dropped any file still being written, since it was already "known".
    private func awaitSettled(_ file: URL, name: String, previous: Int64, checks: Int) {
        queue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            guard self.source != nil, FileManager.default.fileExists(atPath: file.path) else {
                self.pending.remove(name)
                return
            }
            let current = self.fileSize(file)
            switch DownloadFilter.sizeCheck(previous: previous, current: current, checks: checks) {
            case .wait:
                self.awaitSettled(file, name: name, previous: current, checks: checks + 1)
            case .giveUp:
                self.pending.remove(name)
            case .landed:
                self.pending.remove(name)
                let size = DownloadSizeFormatter.string(bytes: current)
                let destination = (file.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                self.onLanded(name, size, destination)
            }
        }
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

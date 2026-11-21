import Foundation
import SwiftUI

/// The only folders this droplet may ever remove. Both roots are this app's
/// own folders; nothing outside them is addressable, so system files and other
/// apps' data cannot be named as a target.
nonisolated enum CleanerAllowList {
    enum Root: String, Sendable, Hashable, Equatable {
        case applicationSupport
        case caches
    }

    /// Relative to `Application Support/<bundle id>/` and `Caches/<bundle id>/`.
    static let applicationSupportPaths: [String] = ["ClipImages", "TrayCopies"]
    static let cachePaths: [String] = ["DroppyCache"]

    static func isAllowed(relativePath: String, root: Root) -> Bool {
        guard !relativePath.isEmpty,
              !relativePath.contains("/"),
              !relativePath.contains("\\"),
              !relativePath.hasPrefix("."),
              relativePath != "..",
              relativePath == (relativePath as NSString).lastPathComponent else { return false }
        switch root {
        case .applicationSupport: return applicationSupportPaths.contains(relativePath)
        case .caches: return cachePaths.contains(relativePath)
        }
    }

    /// Resolves an allowed relative path under the given root and refuses any
    /// result that is not a direct child of that root (a symlink redirect).
    static func resolvedURL(relativePath: String, root: Root, base: URL) -> URL? {
        guard isAllowed(relativePath: relativePath, root: root) else { return nil }
        let resolvedBase = base.resolvingSymlinksInPath().standardizedFileURL
        let candidate = resolvedBase.appendingPathComponent(relativePath, isDirectory: true)
        let isRedirect = (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        guard candidate.deletingLastPathComponent().path == resolvedBase.path,
              !isRedirect else { return nil }
        return candidate
    }
}

struct CleanerTarget: Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let warning: String
    let root: CleanerAllowList.Root
    var relativePath: String
    /// Absolute resolved path pinned at scan time. Deletion requires it to
    /// still agree with a freshly resolved allow-list URL.
    var path: String
    let byteCount: Int64

    var formattedSize: String { CleanerSize.format(byteCount) }
}

nonisolated enum CleanerSize {
    static func format(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(bytes) B" }
        let digits = (unit >= 2 && value == value.rounded()) ? 0 : (value < 10 ? 1 : 0)
        return String(format: "%.\(digits)f %@", value, units[unit])
    }
}

@MainActor
final class CleanerDroplet: ObservableObject {
    static let shared = CleanerDroplet()
    nonisolated static let enabledKey = "settings.droplet.cleaner"

    @Published private(set) var targets: [CleanerTarget] = []
    @Published private(set) var pendingDeletion: [CleanerTarget] = []
    @Published private(set) var isScanning = false
    @Published private(set) var message: String?

    private var scanTask: Task<Void, Never>?

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    func start() {}
    func stop() { scanTask?.cancel(); scanTask = nil; isScanning = false; pendingDeletion = [] }

    func settingsChanged() {}

    /// Sizes are computed off the main thread. The roots are injectable so
    /// tests use temporary folders; production uses this app's own folders.
    func scan(applicationSupport: URL? = nil, caches: URL? = nil) {
        let support = applicationSupport ?? AppRuntime.applicationSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        let cacheRoot = caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        scanTask?.cancel()
        isScanning = true
        let supportPath = support.path
        let cachePath = cacheRoot.path
        scanTask = Task { @MainActor in
            let found = await Task.detached(priority: .utility) {
                Self.collect(supportPath: supportPath, cachePath: cachePath)
            }.value
            guard !Task.isCancelled else { return }
            self.targets = found
            self.isScanning = false
        }
    }

    /// The view calls this with the exact rows it showed in the confirmation.
    /// Nothing is deleted until `confirmDelete()` runs.
    func requestDelete(_ targets: [CleanerTarget]) {
        let valid = targets.filter { Self.validatedURL(for: $0) != nil }
        pendingDeletion = valid
        message = valid.count == targets.count
            ? nil
            : "Some items were refused because they are not in this app's folders."
    }

    func cancelDelete() {
        pendingDeletion = []
    }

    func confirmDelete() {
        guard !pendingDeletion.isEmpty else { return }
        var removed: [String] = []
        for target in pendingDeletion {
            guard let url = Self.validatedURL(for: target) else { continue }
            try? FileManager.default.removeItem(at: url)
            removed.append(target.label)
        }
        pendingDeletion = []
        message = removed.isEmpty
            ? "Nothing was removed."
            : "Removed \(removed.joined(separator: ", "))."
        scan()
    }

    // MARK: Pure helpers

    /// Re-derives the allowed URL from the target and checks that its pinned
    /// path has not changed. A hand-made target pointing anywhere else fails.
    nonisolated static func validatedURL(
        for target: CleanerTarget,
        applicationSupport: URL? = nil,
        caches: URL? = nil
    ) -> URL? {
        let base: URL
        switch target.root {
        case .applicationSupport:
            base = applicationSupport ?? AppRuntime.applicationSupport
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        case .caches:
            base = caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        }
        guard let url = CleanerAllowList.resolvedURL(
            relativePath: target.relativePath,
            root: target.root,
            base: base
        ), url.path == target.path else { return nil }
        return url
    }

    /// Builds the target list from paths only. Pure enough to verify with temp
    /// folders; symlinks are skipped so a redirect can never be measured or
    /// deleted.
    nonisolated static func collect(supportPath: String, cachePath: String) -> [CleanerTarget] {
        var result: [CleanerTarget] = []
        let definitions: [(CleanerAllowList.Root, String, String, String, String)] = [
            (.applicationSupport, "ClipImages", "Saved clipboard images", "Removes images saved with copies.", supportPath),
            (.applicationSupport, "TrayCopies", "Protected file copies", "Removes copies kept for protected originals.", supportPath),
            (.caches, "DroppyCache", "Temporary cache", "Removes this app's generated cache.", cachePath),
        ]
        for (root, relative, label, warning, basePath) in definitions {
            guard let url = CleanerAllowList.resolvedURL(
                relativePath: relative,
                root: root,
                base: URL(fileURLWithPath: basePath, isDirectory: true)
            ) else { continue }
            let size = directorySize(url)
            result.append(CleanerTarget(
                id: "\(root.rawValue)/\(relative)",
                label: label,
                warning: warning,
                root: root,
                relativePath: relative,
                path: url.path,
                byteCount: size
            ))
        }
        return result
    }

    /// Recursive byte count with a hard cap on visited files. Symlinks are
    /// never followed, so this cannot wander outside an allowed folder.
    nonisolated static func directorySize(_ url: URL, limit: Int = 100_000) -> Int64 {
        let manager = FileManager.default
        guard let subpaths = try? manager.subpathsOfDirectory(atPath: url.path) else { return 0 }
        var total: Int64 = 0
        var visited = 0
        for subpath in subpaths {
            guard visited < limit else { break }
            let child = url.appendingPathComponent(subpath)
            let isRedirect = (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
            guard !isRedirect else { continue }
            guard let size = (try? child.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { continue }
            total += Int64(size)
            visited += 1
        }
        return total
    }
}

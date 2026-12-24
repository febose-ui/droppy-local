import Foundation
import SwiftUI

/// The only folders this droplet may ever remove. The first two roots are
/// this app's own folders; the third is exactly `~/.Trash`, whose children
/// may be emptied but which itself is never removed. Nothing else is
/// addressable, so system files and other apps' data cannot be a target.
nonisolated enum CleanerAllowList {
    enum Root: String, Sendable, Hashable, Equatable {
        case applicationSupport
        case caches
        case trash
    }

    /// Relative to `Application Support/<bundle id>/` and `Caches/<bundle id>/`.
    /// `TrayCopies` and `FloatingTrayCopies` are the removed tray features'
    /// legacy folders; `BasketCopies*` are where a Basket slot's protected
    /// originals actually live now.
    static let applicationSupportPaths: [String] =
        ["ClipImages", "TrayCopies", "FloatingTrayCopies"]
        + (0..<BasketSlots.maximum).map(BasketSlots.copiesFolderName)
    static let cachePaths: [String] = ["DroppyCache"]
    /// Exactly `~/.Trash`, relative to the home directory. The leading dot is
    /// why its rule runs before the generic dot-file refusal below.
    static let trashPaths: [String] = [".Trash"]

    static func isAllowed(relativePath: String, root: Root) -> Bool {
        if root == .trash { return relativePath == ".Trash" }
        guard !relativePath.isEmpty,
              !relativePath.contains("/"),
              !relativePath.contains("\\"),
              !relativePath.hasPrefix("."),
              relativePath != "..",
              relativePath == (relativePath as NSString).lastPathComponent else { return false }
        switch root {
        case .applicationSupport: return applicationSupportPaths.contains(relativePath)
        case .caches: return cachePaths.contains(relativePath)
        case .trash: return false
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
    /// tests use temporary folders; production uses this app's own folders
    /// plus `~/.Trash`.
    func scan(applicationSupport: URL? = nil, caches: URL? = nil, home: URL? = nil) {
        let support = applicationSupport ?? AppRuntime.applicationSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        let cacheRoot = caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        let homePath = (home ?? AppRuntime.home).path
        scanTask?.cancel()
        isScanning = true
        let supportPath = support.path
        let cachePath = cacheRoot.path
        scanTask = Task { @MainActor in
            let found = await StructuredOffMain.immediate(priority: .utility) {
                Self.collect(supportPath: supportPath, cachePath: cachePath, homePath: homePath)
            }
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
            : L10n.s("Some items were refused because they are outside the allowed folders.")
    }

    func cancelDelete() {
        pendingDeletion = []
    }

    func confirmDelete() {
        guard !pendingDeletion.isEmpty else { return }
        var removed: [String] = []
        var keptInTrash = 0
        for target in pendingDeletion {
            guard let url = Self.validatedURL(for: target) else { continue }
            if target.root == .trash {
                // Trash empties child-by-child; locked or in-use items stay.
                let outcome = Self.emptyTrash(at: url)
                keptInTrash += outcome.kept
                if outcome.removed > 0 { removed.append(target.label) }
            } else if Self.removeFolder(at: url) {
                removed.append(target.label)
            }
        }
        pendingDeletion = []
        if removed.isEmpty && keptInTrash == 0 {
            message = L10n.s("Nothing was removed.")
        } else if keptInTrash > 0 {
            let base = removed.isEmpty ? "" : L10n.f("Removed %@. ", removed.joined(separator: ", "))
            message = base + L10n.f("%lld locked or in-use Trash items stayed.", keptInTrash)
        } else {
            message = L10n.f("Removed %@.", removed.joined(separator: ", "))
        }
        scan()
    }

    // MARK: Pure helpers

    /// Re-derives the allowed URL from the target and checks that its pinned
    /// path has not changed. A hand-made target pointing anywhere else fails.
    nonisolated static func validatedURL(
        for target: CleanerTarget,
        applicationSupport: URL? = nil,
        caches: URL? = nil,
        home: URL? = nil
    ) -> URL? {
        let base: URL
        switch target.root {
        case .applicationSupport:
            base = applicationSupport ?? AppRuntime.applicationSupport
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        case .caches:
            base = caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
        case .trash:
            base = home ?? AppRuntime.home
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
    /// deleted. `homePath` adds the `~/.Trash` row — pass nil to leave it out.
    nonisolated static func collect(supportPath: String, cachePath: String, homePath: String? = nil) -> [CleanerTarget] {
        var result: [CleanerTarget] = []
        var definitions: [(CleanerAllowList.Root, String, String, String, String)] = [
            (.applicationSupport, "ClipImages", L10n.s("Saved clipboard images"), L10n.s("Removes images saved with copies."), supportPath),
            (.applicationSupport, "TrayCopies", L10n.s("Protected file copies"), L10n.s("Removes copies kept for protected originals."), supportPath),
            (.caches, "DroppyCache", L10n.s("Temporary cache"), L10n.s("Removes this app's generated cache."), cachePath),
        ]
        // Each Basket slot keeps its own copies folder; only list the ones
        // that exist so unused slots don't pad the row.
        for slot in 0..<BasketSlots.maximum {
            let name = BasketSlots.copiesFolderName(forSlot: slot)
            let folder = URL(fileURLWithPath: supportPath, isDirectory: true)
                .appendingPathComponent(name, isDirectory: true)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            definitions.append((.applicationSupport, name,
                                L10n.f("Basket slot %lld copies", slot + 1),
                                L10n.s("Removes copies kept for protected originals."), supportPath))
        }
        if let homePath {
            definitions.append((.trash, ".Trash", L10n.s("Trash"),
                                L10n.s("Empties the Trash. Items inside are deleted permanently."), homePath))
        }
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

    /// Removes a validated non-Trash folder only when it exists and deletion succeeds.
    nonisolated static func removeFolder(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    /// Removes the children of `~/.Trash` only — the folder itself is never
    /// deleted. Bounded like `directorySize`; locked or in-use items are
    /// counted as kept rather than forced or silently skipped.
    nonisolated static func emptyTrash(at url: URL, limit: Int = 50_000) -> (removed: Int, kept: Int) {
        let manager = FileManager.default
        guard let children = try? manager.contentsOfDirectory(atPath: url.path) else { return (0, 0) }
        var removed = 0
        var kept = 0
        for child in children.prefix(limit) {
            do {
                try manager.removeItem(at: url.appendingPathComponent(child))
                removed += 1
            } catch {
                kept += 1
            }
        }
        return (removed, kept)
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

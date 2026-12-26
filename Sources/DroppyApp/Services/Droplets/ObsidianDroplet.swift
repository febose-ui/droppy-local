import AppKit
import Foundation
import SwiftUI

/// Why a path was refused. Each case has a plain explanation for the view.
enum VaultPathError: Error, Equatable, LocalizedError {
    case emptyPath
    case absolutePath
    case traversal
    case outsideVault
    case notAFile
    case notConnected

    var errorDescription: String? {
        switch self {
        case .emptyPath: L10n.s("Enter a note name.")
        case .absolutePath: L10n.s("Use a path inside the vault, not an absolute path.")
        case .traversal: L10n.s("Paths that step above the vault are not allowed.")
        case .outsideVault: L10n.s("That path is outside the vault.")
        case .notAFile: L10n.s("That note does not exist in the vault.")
        case .notConnected: L10n.s("Pick a vault folder first.")
        }
    }
}

/// Path rules for the vault. Everything is resolved through symlinks before the
/// containment test, so a link inside the vault that points outside is refused
/// just as a `../` path is. Used by both reads and writes.
nonisolated enum VaultPaths {
    /// Rejects an untrusted relative path and returns the resolved URL inside
    /// `vault`, or throws. The input must be a relative path with no `..`
    /// components; the final resolved destination must still sit inside the
    /// vault after symlinks are followed.
    static func containedURL(for relative: String, in vault: URL) throws -> URL {
        let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultPathError.emptyPath }
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { throw VaultPathError.absolutePath }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.contains("..") else { throw VaultPathError.traversal }

        let resolvedVault = vault.resolvingSymlinksInPath().standardizedFileURL
        let candidate = URL(fileURLWithPath: trimmed, relativeTo: resolvedVault)
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard isDescendant(resolvedCandidate, of: resolvedVault) else { throw VaultPathError.outsideVault }
        return resolvedCandidate
    }

    /// Validates an absolute URL (for example one chosen in a file dialog or
    /// read from a saved bookmark) against the vault root.
    static func containedAbsoluteURL(_ url: URL, in vault: URL) throws -> URL {
        let resolvedVault = vault.resolvingSymlinksInPath().standardizedFileURL
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard isDescendant(resolved, of: resolvedVault) else { throw VaultPathError.outsideVault }
        return resolved
    }

    /// True when `child` is `parent` itself or sits beneath it, compared on
    /// whole path components so `/vault-other` never passes as inside `/vault`.
    static func isDescendant(_ child: URL, of parent: URL) -> Bool {
        let childPath = trimmed(child.path)
        let parentPath = trimmed(parent.path)
        return childPath == parentPath || childPath.hasPrefix(parentPath + "/")
    }

    private static func trimmed(_ path: String) -> String {
        var value = path
        while value.count > 1, value.last == "/" { value.removeLast() }
        return value
    }
}

struct VaultNote: Equatable, Identifiable, Sendable {
    let relativePath: String
    var id: String { relativePath }
    var name: String { (relativePath as NSString).lastPathComponent }
}

@MainActor
final class ObsidianDroplet: ObservableObject {
    static let shared = ObsidianDroplet()
    nonisolated static let enabledKey = "settings.droplet.obsidian"
    nonisolated static let bookmarkKey = "settings.droplet.obsidian.bookmark"

    @Published private(set) var vaultName: String?
    @Published private(set) var notes: [VaultNote] = []
    @Published var message: String?
    /// Whether the current `message` reports a success — kept as a flag so the
    /// view does not prefix-match a localized string to pick the mint tint.
    @Published var messageIsSuccess = false
    @Published var selectedNote: String?
    @Published var draft = ""

    private var vaultURL: URL?
    private var accessedURL: URL?
    private var isAccessing = false

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    func start() {
        guard Self.isEnabled else { return }
        restoreVault()
    }

    isolated deinit {
        releaseAccess()
    }

    func stop() {
        releaseAccess()
        vaultURL = nil
        vaultName = nil
        notes = []
    }

    func settingsChanged() {
        if Self.isEnabled { restoreVault() } else { stop() }
    }

    /// Owner picked a folder in the dialog. The app never scans outside it.
    func chooseVault() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = L10n.s("Choose the vault folder. Droppy only reads and appends markdown notes inside it.")
        panel.begin { [weak self] reply in
            guard reply == .OK, let url = panel.url else { return }
            onMain {
                do { try self?.connect(to: url) }
                catch {
                    self?.message = error.localizedDescription
                    self?.messageIsSuccess = false
                }
            }
        }
    }

    /// Saves a bookmark for the chosen folder and starts using it. Tests can
    /// inject a defaults domain and a folder without opening a dialog.
    func connect(to url: URL, defaults: UserDefaults = .droppy) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw VaultPathError.notAFile
        }
        releaseAccess()
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if let data = Self.bookmarkData(for: resolved) {
            defaults.set(data, forKey: Self.bookmarkKey)
        }
        defaults.set(true, forKey: Self.enabledKey)
        vaultURL = resolved
        vaultName = resolved.lastPathComponent
        refreshNotes()
        message = L10n.f("Vault opened: %@.", resolved.lastPathComponent)
        messageIsSuccess = true
    }

    func disconnect(defaults: UserDefaults = .droppy) {
        releaseAccess()
        vaultURL = nil
        vaultName = nil
        notes = []
        selectedNote = nil
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.set(false, forKey: Self.enabledKey)
        message = L10n.s("Vault disconnected.")
        messageIsSuccess = false
    }

    private func restoreVault() {
        guard let data = UserDefaults.droppy.data(forKey: Self.bookmarkKey),
              let url = Self.url(fromBookmark: data) else { return }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            message = L10n.s("The saved vault folder is gone. Pick it again.")
            messageIsSuccess = false
            return
        }
        releaseAccess()
        if url.startAccessingSecurityScopedResource() {
            accessedURL = url
            isAccessing = true
        }
        vaultURL = resolved
        vaultName = resolved.lastPathComponent
        refreshNotes()
    }

    private func releaseAccess() {
        if isAccessing, let accessedURL { accessedURL.stopAccessingSecurityScopedResource() }
        accessedURL = nil
        isAccessing = false
    }

    /// Lists markdown notes inside the vault. A symlink that leaves the vault
    /// is skipped; no other folder is ever enumerated.
    func refreshNotes() {
        guard let vaultURL else { notes = []; return }
        let enumerator = FileManager.default.enumerator(
            at: vaultURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        var found: [VaultNote] = []
        while let entry = enumerator?.nextObject() as? URL, found.count < 500 {
            guard entry.pathExtension.lowercased() == "md" else { continue }
            guard let valid = try? VaultPaths.containedAbsoluteURL(entry, in: vaultURL),
                  let values = try? valid.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            let relative = valid.path.dropFirst(trimmedPath(vaultURL).count + 1)
            found.append(VaultNote(relativePath: String(relative)))
        }
        notes = found.sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
        if let selectedNote, !notes.contains(where: { $0.relativePath == selectedNote }) {
            self.selectedNote = notes.first?.relativePath
        } else if selectedNote == nil {
            self.selectedNote = notes.first?.relativePath
        }
    }

    /// Appends a line to a note inside the vault. Every write is checked again
    /// at the moment of the write, not just when the note was listed.
    func append(to relativePath: String, text: String) throws {
        guard let vaultURL else { throw VaultPathError.notConnected }
        let target = try VaultPaths.containedURL(for: relativePath, in: vaultURL)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { throw VaultPathError.notAFile }
        let addition = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addition.isEmpty else { return }
        // Never fall back to "" on a read/encoding error — overwriting would
        // silently destroy the note instead of reporting the failure.
        let existing = try String(contentsOf: target, encoding: .utf8)
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let updated = existing + separator + addition + "\n"
        try updated.write(to: target, atomically: true, encoding: .utf8)
        message = L10n.f("Appended to %@.", target.lastPathComponent)
        messageIsSuccess = true
    }

    private func trimmedPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // MARK: Bookmarks

    /// Security-scoped where the OS allows it; a plain bookmark otherwise.
    /// Nothing is stored until the owner has chosen the folder.
    nonisolated static func bookmarkData(for url: URL) -> Data? {
        if let secured = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) { return secured }
        return try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    nonisolated static func url(fromBookmark data: Data) -> URL? {
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
            return url
        }
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }
}

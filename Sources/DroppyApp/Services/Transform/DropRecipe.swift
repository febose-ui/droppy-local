import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A saved, repeatable image-drop workflow: resize copies down to `maxEdge`
/// without upscaling, convert to `outputFormat`, append `suffix`, and write
/// deterministically (never overwriting) into an explicitly selected folder.
struct DropRecipe: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var maxEdge: Int
    var outputFormat: FileConverter.ImageFormat
    var quality: Double
    var suffix: String
    /// Explicitly user-selected output folder path; nil until chosen.
    var destinationPath: String?

    static let maxEdgeRange = 64...16_384
    static let qualityRange = 0.1...1.0
    static let maxSuffixLength = 64

    init(
        id: UUID = UUID(),
        name: String,
        maxEdge: Int = 1600,
        outputFormat: FileConverter.ImageFormat = .jpeg,
        quality: Double = 0.85,
        suffix: String = "-web",
        destinationPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.maxEdge = maxEdge
        self.outputFormat = outputFormat
        self.quality = quality
        self.suffix = suffix
        self.destinationPath = destinationPath
    }

    static var defaultStarter: DropRecipe {
        DropRecipe(
            name: L10n.s("Web Screenshots"),
            maxEdge: 1600,
            outputFormat: .jpeg,
            quality: 0.85,
            suffix: "-web",
            destinationPath: nil
        )
    }

    var destinationURL: URL? {
        guard let destinationPath, !destinationPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: destinationPath, isDirectory: true)
    }

    /// Pure in-memory presence check (zero filesystem I/O).
    var hasDestinationPath: Bool {
        destinationURL != nil
    }

    /// Pure in-memory one-line description for compact surfaces (zero filesystem I/O).
    var shortSummary: String {
        let base = L10n.f("≤%lld px · %@", maxEdge, outputFormat.rawValue)
        let trimmedSuffix = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedSuffix.isEmpty ? base : "\(base) · \(trimmedSuffix)"
    }

    enum ValidationIssue: Equatable, Sendable {
        case emptyName
        case invalidMaxEdge
        case invalidQuality
        case unsafeSuffix
        case missingDestination
        case destinationSymlink
        case destinationNotDirectory
        case destinationNotWritable
        case destinationIdentityUnverified

        var message: String {
            switch self {
            case .emptyName:
                L10n.s("Give this recipe a name before running.")
            case .invalidMaxEdge:
                L10n.s("Max edge must be between 64 and 16384 pixels.")
            case .invalidQuality:
                L10n.s("Quality must be between 10% and 100%.")
            case .unsafeSuffix:
                L10n.s("Suffix cannot include slashes, colons, or '..'.")
            case .missingDestination:
                L10n.s("Choose a destination folder before running.")
            case .destinationSymlink:
                L10n.s("Choose a real destination folder, not a symbolic link.")
            case .destinationNotDirectory:
                L10n.s("The destination folder no longer exists or is not a folder.")
            case .destinationNotWritable:
                L10n.s("The destination folder is read-only. Choose a writable folder.")
            case .destinationIdentityUnverified:
                L10n.s("The original destination folder couldn’t be verified. Choose a destination and restage the files.")
            }
        }
    }

    /// Validates configuration and destination safety before running.
    func validationIssues() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.emptyName)
        }
        if !Self.maxEdgeRange.contains(maxEdge) {
            issues.append(.invalidMaxEdge)
        }
        if quality.isNaN || !Self.qualityRange.contains(quality) {
            issues.append(.invalidQuality)
        }
        if !Self.isSafeSuffix(suffix) {
            issues.append(.unsafeSuffix)
        }
        guard let path = destinationPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            issues.append(.missingDestination)
            return issues
        }
        if let destIssue = DropRecipeFS.validateDestination(path: path) {
            issues.append(destIssue)
        }
        return issues
    }

    static func isSafeSuffix(_ raw: String) -> Bool {
        guard raw.count <= maxSuffixLength else { return false }
        if raw.contains("/") || raw.contains("\\") || raw.contains(":") || raw.contains("..") {
            return false
        }
        if raw.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            return false
        }
        return true
    }
}

// MARK: - Low-level filesystem safety helpers

enum DropRecipeFS {
    static func matchesDestination(_ url: URL?, expected: String?) -> Bool {
        guard let url, let expected, FileIdentity.isStable(expected) else { return false }
        return FileIdentity.matches(expected, url) == true
    }

    private final class ProbeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable (String) -> Void)?

        func set(_ newHandler: (@Sendable (String) -> Void)?) {
            lock.lock()
            handler = newHandler
            lock.unlock()
        }

        func record(_ path: String) {
            lock.lock()
            let current = handler
            lock.unlock()
            current?(path)
        }
    }

    private static let probe = ProbeBox()

    /// Optional test hook invoked on every filesystem check in `DropRecipeFS`.
    /// Remains `nil` in production (zero overhead).
    static func setAccessProbe(_ handler: (@Sendable (String) -> Void)?) {
        probe.set(handler)
    }

    /// Checks only the final path component with `lstat`, so parent symlinks
    /// like `/var -> /private/var` never falsely flag a real directory.
    static func isSymbolicLink(path: String) -> Bool {
        probe.record(path)
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// True if ANY directory entry exists at `path`, including regular files,
    /// subdirectories, and dangling symlinks.
    static func entryExists(path: String) -> Bool {
        probe.record(path)
        var st = stat()
        return lstat(path, &st) == 0
    }

    /// Validates that `path` itself is an existing, non-symlink, writable directory.
    static func validateDestination(path: String) -> DropRecipe.ValidationIssue? {
        probe.record(path)
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        var st = stat()
        guard lstat(trimmed, &st) == 0 else { return .destinationNotDirectory }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK { return .destinationSymlink }
        if kind != S_IFDIR { return .destinationNotDirectory }
        guard access(trimmed, W_OK | X_OK) == 0 else { return .destinationNotWritable }
        return nil
    }
}

// MARK: - Persistence store

/// Persists saved Drop Recipes in `UserDefaults` with versioned JSON and
/// fail-safe recovery if stored data is malformed.
@MainActor
final class DropRecipeStore: ObservableObject {
    static let shared = DropRecipeStore()
    static let storageKey = "droppy.dropRecipes.v1"
    static let currentSchemaVersion = 1

    @Published private(set) var recipes: [DropRecipe] = []
    @Published var selectedID: UUID?
    /// Non-nil when persisted recipe JSON was malformed and skipped/ignored.
    @Published private(set) var loadWarning: String?

    private let defaults: UserDefaults
    private var hasCorruptStoredData = false

    private struct Envelope: Codable {
        let schemaVersion: Int
        let recipes: [DropRecipe]
    }

    private struct LossyEnvelope: Decodable {
        let schemaVersion: Int
        let recipes: [LossyRecipe]
    }

    private struct LossyRecipe: Decodable {
        let value: DropRecipe?
        init(from decoder: Decoder) throws {
            value = try? DropRecipe(from: decoder)
        }
    }

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        load()
    }

    /// The preference domain backing this store. Search-initiated Basket
    /// publication must use the same domain rather than the real app defaults
    /// in isolated probes and tests.
    var defaultsDomain: UserDefaults { defaults }

    var selectedRecipe: DropRecipe? {
        guard let selectedID else { return recipes.first }
        return recipes.first(where: { $0.id == selectedID }) ?? recipes.first
    }

    func select(_ id: UUID?) {
        if let id, recipes.contains(where: { $0.id == id }) {
            selectedID = id
        } else {
            selectedID = recipes.first?.id
        }
    }

    @discardableResult
    func create(
        name: String = L10n.s("New Recipe"),
        maxEdge: Int = 1600,
        outputFormat: FileConverter.ImageFormat = .jpeg,
        quality: Double = 0.85,
        suffix: String = "-web",
        destinationPath: String? = nil
    ) -> DropRecipe {
        let recipe = DropRecipe(
            name: name,
            maxEdge: maxEdge,
            outputFormat: outputFormat,
            quality: quality,
            suffix: suffix,
            destinationPath: destinationPath
        )
        recipes.append(recipe)
        selectedID = recipe.id
        save()
        return recipe
    }

    func update(_ recipe: DropRecipe) {
        guard let index = recipes.firstIndex(where: { $0.id == recipe.id }) else { return }
        recipes[index] = recipe
        save()
    }

    func rename(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = recipes.firstIndex(where: { $0.id == id }) else { return }
        recipes[index].name = trimmed
        save()
    }

    func delete(id: UUID) {
        guard let index = recipes.firstIndex(where: { $0.id == id }) else { return }
        recipes.remove(at: index)
        if selectedID == id {
            selectedID = recipes.first?.id
        }
        save()
    }

    private func load() {
        loadWarning = nil
        hasCorruptStoredData = false
        guard let raw = defaults.data(forKey: Self.storageKey) else {
            let starter = DropRecipe.defaultStarter
            recipes = [starter]
            selectedID = starter.id
            return
        }
        guard let decoded = try? JSONDecoder().decode(LossyEnvelope.self, from: raw),
              decoded.schemaVersion == Self.currentSchemaVersion else {
            hasCorruptStoredData = true
            recipes = []
            selectedID = nil
            loadWarning = L10n.s("Saved recipes couldn’t be read. Create a new recipe to replace them.")
            return
        }
        let valid = decoded.recipes.compactMap(\.value).filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && DropRecipe.maxEdgeRange.contains($0.maxEdge)
                && !$0.quality.isNaN
                && DropRecipe.qualityRange.contains($0.quality)
                && DropRecipe.isSafeSuffix($0.suffix)
        }
        if valid.count != decoded.recipes.count {
            loadWarning = L10n.s("Some malformed saved recipes were skipped.")
        }
        recipes = valid
        selectedID = valid.first?.id
    }

    private func save() {
        let envelope = Envelope(schemaVersion: Self.currentSchemaVersion, recipes: recipes)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        defaults.set(data, forKey: Self.storageKey)
        hasCorruptStoredData = false
        loadWarning = nil
    }
}

// MARK: - Dry-run planner


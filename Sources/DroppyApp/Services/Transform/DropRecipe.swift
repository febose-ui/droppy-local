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

/// Staged input file with its `FileIdentity` captured at drop/selection time
/// so point-of-use execution never processes a moved or replaced file.
struct DropRecipeInput: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let capturedIdentity: String?
    let copyFailed: Bool

    init(id: UUID = UUID(), url: URL, capturedIdentity: String? = nil, copyFailed: Bool = false) {
        self.id = id
        self.url = url.standardizedFileURL
        self.capturedIdentity = capturedIdentity
        self.copyFailed = copyFailed
    }

    static func stage(_ urls: [URL]) -> [DropRecipeInput] {
        urls.filter(\.isFileURL).map { raw in
            let std = raw.standardizedFileURL
            let identity = DropRecipeFS.isSymbolicLink(path: std.path) ? nil : FileIdentity.current(for: std)
            return DropRecipeInput(url: std, capturedIdentity: identity)
        }
    }
}

enum DropRecipeSkipReason: String, Codable, CaseIterable, Sendable {
    case symbolicLink, missing, moved, replaced, inaccessible, folder, notRegularFile, unsupportedImage, unverifiedIdentity, changedIdentity, duplicate, copyFailed

    var message: String {
        switch self {
        case .symbolicLink: L10n.s("Symbolic links are skipped for safety.")
        case .missing: L10n.s("File no longer exists.")
        case .moved: L10n.s("File moved from its recorded location.")
        case .replaced: L10n.s("A different file now uses this path.")
        case .inaccessible: L10n.s("Droppy can’t access this file.")
        case .folder: L10n.s("Folders aren’t supported by image recipes.")
        case .notRegularFile: L10n.s("Only regular PNG and JPEG files are supported.")
        case .unsupportedImage: L10n.s("Only PNG and JPEG images are supported.")
        case .unverifiedIdentity: L10n.s("File identity couldn’t be verified.")
        case .changedIdentity: L10n.s("Input file moved or changed before running.")
        case .duplicate: L10n.s("This original already appears earlier in the staged list.")
        case .copyFailed: L10n.s("Basket couldn’t copy this file, so it can’t be verified.")
        }
    }
}

struct DropRecipePlanItem: Identifiable, Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case ready(proposedFilename: String, destinationURL: URL, collisionRenamed: Bool)
        case unsupported(reason: DropRecipeSkipReason)
    }

    let id: UUID
    let input: DropRecipeInput
    let sourceName: String
    let outcome: Outcome

    var isReady: Bool {
        if case .ready = outcome { return true }
        return false
    }

    var isCollisionRenamed: Bool {
        if case .ready(_, _, let renamed) = outcome { return renamed }
        return false
    }
}

struct DropRecipePlan: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let limit: Int
        let remainingReadyCount: Int
    }

    let recipe: DropRecipe
    let destinationIdentity: String?
    let validationIssues: [DropRecipe.ValidationIssue]
    let items: [DropRecipePlanItem]
    let part: Part?

    var readyCount: Int { items.filter(\.isReady).count }
    var collisionCount: Int { items.filter(\.isCollisionRenamed).count }
    var unsupportedCount: Int { items.count - readyCount }
    var readyOverflowCount: Int { max(0, readyCount - DropRecipeHistoryStore.maxReportsPerBatch) }
    var canRun: Bool {
        validationIssues.isEmpty && (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(readyCount)
    }

    var skipsToSummarize: [DropRecipeSkipReason: Int] {
        guard items.count > DropRecipeHistoryStore.maxReportsPerBatch else { return [:] }
        return items.reduce(into: [:]) { counts, item in
            if case .unsupported(let reason) = item.outcome {
                counts[reason, default: 0] += 1
            }
        }
    }
}

enum DropRecipePlanner {
    private static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg"]

    /// Builds a deterministic dry-run preview without modifying any files.
    static func plan(
        recipe: DropRecipe,
        inputs: [DropRecipeInput],
        expectedDestinationIdentity: String? = nil,
        partLimit: Int? = nil,
        verifyInputs: Bool = false,
        classifyInputStates: Bool = false
    ) -> DropRecipePlan {
        var issues = recipe.validationIssues()
        let destDir = recipe.destinationURL
        let identity = expectedDestinationIdentity ?? (issues.isEmpty ? destDir.flatMap(FileIdentity.current) : nil)
        if issues.isEmpty, let expectedDestinationIdentity, let destDir,
           FileIdentity.matches(expectedDestinationIdentity, destDir) != true {
            issues.append(.destinationIdentityUnverified)
        }
        if issues.isEmpty, partLimit != nil, identity.map(FileIdentity.isStable) != true {
            issues.append(.destinationIdentityUnverified)
        }
        let ext = recipe.outputFormat.fileExtension
        var reservedLower = Set<String>()
        var nextNumberByStemLower: [String: Int] = [:]
        var seenIdentities = Set<String>()
        var selected = 0
        var deferred = 0

        let planned: [DropRecipePlanItem] = inputs.compactMap { input in
            guard !Task.isCancelled else { return nil }
            let name = input.url.lastPathComponent
            if let reason = unsupportedReason(for: input, verifyIdentity: partLimit != nil || verifyInputs, classifyInputStates: classifyInputStates) {
                return DropRecipePlanItem(id: input.id, input: input, sourceName: name, outcome: .unsupported(reason: reason))
            }
            if (partLimit != nil || verifyInputs), let identity = input.capturedIdentity, !seenIdentities.insert(identity).inserted {
                return DropRecipePlanItem(id: input.id, input: input, sourceName: name, outcome: .unsupported(reason: .duplicate))
            }
            if let partLimit, selected >= partLimit {
                deferred += 1
                return nil
            }
            selected += 1
            let stem = outputStem(for: input.url, suffix: recipe.suffix)
            let allocation = allocateFilename(
                stem: stem,
                ext: ext,
                in: destDir,
                reservedLower: &reservedLower,
                nextNumberByStemLower: &nextNumberByStemLower
            )
            let targetURL = (destDir ?? input.url.deletingLastPathComponent()).appendingPathComponent(allocation.filename)
            return DropRecipePlanItem(
                id: input.id,
                input: input,
                sourceName: name,
                outcome: .ready(proposedFilename: allocation.filename, destinationURL: targetURL, collisionRenamed: allocation.renamed)
            )
        }

        return DropRecipePlan(recipe: recipe, destinationIdentity: identity, validationIssues: issues, items: planned,
                              part: partLimit.map { .init(limit: min($0, max(1, selected + deferred)), remainingReadyCount: deferred) })
    }

    static func outputStem(for url: URL, suffix: String) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        let cleanBase = base.isEmpty ? "image" : base
        return cleanBase + suffix
    }

    static func allocateFilename(
        stem: String,
        ext: String,
        in directory: URL?,
        reservedLower: inout Set<String>
    ) -> (filename: String, renamed: Bool) {
        var nextByStem: [String: Int] = [:]
        return allocateFilename(stem: stem, ext: ext, in: directory, reservedLower: &reservedLower, nextNumberByStemLower: &nextByStem)
    }

    static func allocateFilename(
        stem: String,
        ext: String,
        in directory: URL?,
        reservedLower: inout Set<String>,
        nextNumberByStemLower: inout [String: Int]
    ) -> (filename: String, renamed: Bool) {
        let stemKey = "\(stem.lowercased()).\(ext.lowercased())"
        var number = max(1, nextNumberByStemLower[stemKey] ?? 1)
        while true {
            let candidate = number == 1 ? "\(stem).\(ext)" : "\(stem)-\(number).\(ext)"
            let lower = candidate.lowercased()
            if !reservedLower.contains(lower),
               directory.map({ DropRecipeFS.entryExists(path: $0.appendingPathComponent(candidate).path) }) != true {
                reservedLower.insert(lower)
                nextNumberByStemLower[stemKey] = number + 1
                return (candidate, number > 1)
            }
            number += 1
        }
    }

    static func unsupportedReason(
        for input: DropRecipeInput,
        verifyIdentity: Bool = false,
        classifyInputStates: Bool = false
    ) -> DropRecipeSkipReason? {
        if input.copyFailed { return .copyFailed }
        let path = input.url.path
        if DropRecipeFS.isSymbolicLink(path: path) { return .symbolicLink }
        var st = stat()
        guard lstat(path, &st) == 0 else {
            if classifyInputStates, movedOriginalPath(for: input) != nil { return .moved }
            return .missing
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFDIR { return .folder }
        if kind != S_IFREG { return .notRegularFile }
        let ext = input.url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return .unsupportedImage }
        guard let identity = input.capturedIdentity else { return .unverifiedIdentity }
        if classifyInputStates, access(path, R_OK) != 0 { return .inaccessible }
        if verifyIdentity, !FileIdentity.isStable(identity) { return .unverifiedIdentity }
        if verifyIdentity {
            switch FileIdentity.matches(identity, input.url) {
            case .some(true): return nil
            case .some(false): return classifyInputStates ? .replaced : .changedIdentity
            case .none: return classifyInputStates ? .inaccessible : .changedIdentity
            }
        }
        return nil
    }

    /// Detects that the exact captured file still exists elsewhere without following it.
    private static func movedOriginalPath(for input: DropRecipeInput) -> String? {
        guard let recorded = input.capturedIdentity,
              let found = FileIdentity.currentPath(for: recorded, onVolumeOf: input.url.path) else { return nil }
        let candidate = URL(fileURLWithPath: found).standardizedFileURL
        guard candidate.resolvingSymlinksInPath().path != input.url.resolvingSymlinksInPath().path,
              !DropRecipeFS.isSymbolicLink(path: candidate.path),
              FileIdentity.matches(recorded, candidate) == true else { return nil }
        var st = stat()
        guard lstat(candidate.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return candidate.path
    }
}

// MARK: - Execution engine

struct DropRecipeRunProgress: Equatable, Sendable {
    let completed: Int
    let total: Int
    let currentFilename: String?

    var transformProgress: TransformProgress {
        TransformProgress.of(completed, total)
    }
}

struct DropRecipeItemReport: Identifiable, Codable, Equatable, Sendable {
    enum Status: Codable, Equatable, Sendable {
        case succeeded(outputURL: URL, width: Int, height: Int)
        case skipped(reason: String)
        case failed(reason: String)
        case cancelled
        /// Persisted only while a batch is actively processing this file; normalized
        /// to `.unconfirmed` if found on disk after an unexpected quit or crash.
        case inProgress
        /// Persisted for files that had not yet begun when a batch was interrupted.
        case notAttempted
        /// A file that was mid-flight when the process stopped (including the
        /// publish-before-receipt boundary). Never claimed as succeeded or failed,
        /// and never implicitly re-run.
        case unconfirmed

        var isSkipped: Bool {
            if case .skipped = self { return true }
            return false
        }

        private enum CodingKeys: String, CodingKey {
            case kind, outputPath, width, height, reason
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try c.decode(String.self, forKey: .kind)
            switch kind {
            case "succeeded":
                let path = try c.decode(String.self, forKey: .outputPath)
                let width = try c.decode(Int.self, forKey: .width)
                let height = try c.decode(Int.self, forKey: .height)
                self = .succeeded(outputURL: URL(fileURLWithPath: path), width: width, height: height)
            case "skipped":
                self = .skipped(reason: try c.decode(String.self, forKey: .reason))
            case "failed":
                self = .failed(reason: try c.decode(String.self, forKey: .reason))
            case "cancelled":
                self = .cancelled
            case "inProgress":
                self = .inProgress
            case "notAttempted":
                self = .notAttempted
            case "unconfirmed":
                self = .unconfirmed
            default:
                throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown status kind \(kind)")
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .succeeded(let url, let width, let height):
                try c.encode("succeeded", forKey: .kind)
                try c.encode(url.standardizedFileURL.path, forKey: .outputPath)
                try c.encode(width, forKey: .width)
                try c.encode(height, forKey: .height)
            case .skipped(let reason):
                try c.encode("skipped", forKey: .kind)
                try c.encode(reason, forKey: .reason)
            case .failed(let reason):
                try c.encode("failed", forKey: .kind)
                try c.encode(reason, forKey: .reason)
            case .cancelled:
                try c.encode("cancelled", forKey: .kind)
            case .inProgress:
                try c.encode("inProgress", forKey: .kind)
            case .notAttempted:
                try c.encode("notAttempted", forKey: .kind)
            case .unconfirmed:
                try c.encode("unconfirmed", forKey: .kind)
            }
        }
    }

    let id: UUID
    let sourceURL: URL
    let sourceName: String
    /// Captured `FileIdentity` of the original input at staging time.
    let sourceIdentity: String?
    /// Captured `FileIdentity` of the written output at placement time.
    let outputIdentity: String?
    let status: Status

    init(
        id: UUID,
        sourceURL: URL,
        sourceName: String,
        sourceIdentity: String? = nil,
        outputIdentity: String? = nil,
        status: Status
    ) {
        self.id = id
        self.sourceURL = sourceURL.standardizedFileURL
        self.sourceName = sourceName
        self.sourceIdentity = sourceIdentity
        self.outputIdentity = outputIdentity
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourcePath, sourceName, sourceIdentity, outputIdentity, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        let path = try c.decode(String.self, forKey: .sourcePath)
        sourceURL = URL(fileURLWithPath: path).standardizedFileURL
        sourceName = try c.decode(String.self, forKey: .sourceName)
        sourceIdentity = try c.decodeIfPresent(String.self, forKey: .sourceIdentity)
        outputIdentity = try c.decodeIfPresent(String.self, forKey: .outputIdentity)
        status = try c.decode(Status.self, forKey: .status)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sourceURL.standardizedFileURL.path, forKey: .sourcePath)
        try c.encode(sourceName, forKey: .sourceName)
        try c.encodeIfPresent(sourceIdentity, forKey: .sourceIdentity)
        try c.encodeIfPresent(outputIdentity, forKey: .outputIdentity)
        try c.encode(status, forKey: .status)
    }
}

struct DropRecipeSummary: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let recipeID: UUID?
    let recipeName: String
    /// Immutable recipe snapshot executed for this batch.
    let recipeSnapshot: DropRecipe?
    let destinationURL: URL?
    let destinationIdentity: String?
    let reports: [DropRecipeItemReport]
    let wasCancelled: Bool
    let finishedAt: Date
    let unapprovedReadyCount: Int?
    /// Archive id of the first batch of the approved multipart job this run
    /// continues, carried from the durable part handoff. Nil for standalone
    /// runs and first parts.
    let jobID: UUID?
    /// Approved position within the job carried from the durable part handoff
    /// (root implicitly 1, continuations 2, 3, …); nil for roots and for
    /// continuations approved before the index existed.
    let jobPartIndex: Int?

    init(
        id: UUID = UUID(),
        recipeID: UUID? = nil,
        recipeName: String,
        recipeSnapshot: DropRecipe? = nil,
        destinationURL: URL?,
        destinationIdentity: String? = nil,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool,
        finishedAt: Date = Date(),
        unapprovedReadyCount: Int? = nil,
        jobID: UUID? = nil,
        jobPartIndex: Int? = nil
    ) {
        self.id = id
        self.recipeID = recipeID ?? recipeSnapshot?.id
        self.recipeName = recipeName
        self.recipeSnapshot = recipeSnapshot
        self.destinationURL = destinationURL
        self.destinationIdentity = destinationIdentity
        self.reports = reports
        self.wasCancelled = wasCancelled
        self.finishedAt = finishedAt
        self.unapprovedReadyCount = unapprovedReadyCount
        self.jobID = jobID
        self.jobPartIndex = jobPartIndex
    }

    var succeededURLs: [URL] {
        reports.compactMap {
            if case .succeeded(let url, _, _) = $0.status { return url }
            return nil
        }
    }
    var succeededCount: Int { succeededURLs.count }
    var skippedCount: Int {
        reports.filter { if case .skipped = $0.status { return true }; return false }.count
    }
    var failedCount: Int {
        reports.filter { if case .failed = $0.status { return true }; return false }.count
    }
    var cancelledCount: Int {
        reports.filter { if case .cancelled = $0.status { return true }; return false }.count
    }
    var notAttemptedCount: Int {
        reports.filter { $0.status == .notAttempted }.count
    }
    var unconfirmedCount: Int {
        reports.filter { $0.status == .unconfirmed }.count
    }
}


enum DropRecipeResultKind: Equatable, Sendable {
    case success, partial, cancelled, blocked, interrupted

    init(summary: DropRecipeSummary) {
        if summary.notAttemptedCount > 0 || summary.unconfirmedCount > 0 {
            self = .interrupted
        } else if summary.wasCancelled || summary.cancelledCount > 0 {
            self = .cancelled
        } else if summary.succeededCount == 0 {
            self = .blocked
        } else if summary.failedCount + summary.skippedCount + summary.cancelledCount > 0 {
            self = .partial
        } else {
            self = .success
        }
    }

    var title: String {
        switch self {
        case .success: L10n.s("Recipe succeeded")
        case .partial: L10n.s("Recipe partially completed")
        case .cancelled: L10n.s("Recipe cancelled")
        case .blocked: L10n.s("Recipe blocked")
        case .interrupted: L10n.s("Batch stopped")
        }
    }
}

enum DropRecipeRunner {
    struct JournalHooks: Sendable {
        let batchID: UUID
        let storage: DropRecipeHistoryStorage
        let onHistoryChange: (@MainActor @Sendable (DropRecipeHistoryStorage.Mutation, Bool) -> Void)?
        let afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)?
        let afterArchiveCommit: (@Sendable () -> Void)?
        let draft: DropRecipeDraft?
        let transfer: DropRecipePartTransfer?
        let replacingTransfer: DropRecipePartTransfer?
        /// Approved multipart job root this run continues; persisted on the
        /// journaled and archived batch records so later parts stay linked.
        let jobID: UUID?
        /// Approved position within that job, persisted alongside `jobID` so
        /// same-second continuations keep their true approval order.
        let jobPartIndex: Int?
        let beforeTransferWrite: (@Sendable () -> Void)?
        let afterTransferWrite: (@Sendable () -> Void)?
        let afterDraftAdvance: (@Sendable () -> Void)?
        let afterJournalBegin: (@Sendable () -> Void)?
    }

    /// Runs a validated dry-run plan serially on a single bounded background
    /// task, revalidating each input's identity and destination safety at point
    /// of use, writing via hidden temp + atomic POSIX `link(2)` so nothing is
    /// ever overwritten and partial files are always cleaned up.
    ///
    /// When `journal` is provided, writes atomic journal checkpoints before
    /// starting each file (`.inProgress`) and immediately after each file
    /// completes (durable outcome receipt including `outputIdentity`).
    /// Stopping between files preserves durable receipts + `.notAttempted`;
    /// stopping after publish before receipt leaves the item `.inProgress` on
    /// disk so relaunch reports it conservatively as `.unconfirmed`.
    static func execute(
        plan: DropRecipePlan,
        journal: JournalHooks? = nil,
        progress: (@Sendable (DropRecipeRunProgress) -> Void)? = nil,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil
    ) async -> DropRecipeSummary {
        let batchID = journal?.batchID ?? UUID()
        let recipe = plan.recipe
        let destDir = recipe.destinationURL
        let total = plan.items.count
        let skipsToSummarize = journal == nil ? [:] : plan.skipsToSummarize
        var reports = plan.items.map { item in
            if case .unsupported(let reason) = item.outcome { return report(for: item, status: .skipped(reason: reason.message)) }
            return report(for: item, status: .notAttempted)
        }
        var wasCancelled = false
        func summary() -> DropRecipeSummary {
            DropRecipeSummary(id: batchID, recipeName: recipe.name, recipeSnapshot: recipe,
                              destinationURL: destDir, destinationIdentity: plan.destinationIdentity,
                              reports: reports, wasCancelled: wasCancelled, unapprovedReadyCount: plan.part?.remainingReadyCount,
                              jobID: journal?.jobID, jobPartIndex: journal?.jobPartIndex)
        }

        do {
            if let journal {
                let initial = DropRecipeBatchRecord(
                    id: batchID, recipe: recipe, reports: reports, wasCancelled: false, completionState: .inProgress,
                    destinationIdentity: plan.destinationIdentity, inputCount: total,
                    unapprovedReadyCount: plan.part?.remainingReadyCount, jobID: journal.jobID,
                    jobPartIndex: journal.jobPartIndex
                )
                try await journal.storage.begin(initial.summarizingSkips(skipsToSummarize), draft: journal.draft,
                                                transfer: journal.transfer, replacingTransfer: journal.replacingTransfer,
                                                reviewedIDs: Set(plan.items.map(\.id)),
                                                beforeTransferWrite: journal.beforeTransferWrite,
                                                afterTransferWrite: journal.afterTransferWrite,
                                                afterDraftAdvance: journal.afterDraftAdvance)
                journal.afterJournalBegin?()
            }
            let issues = recipe.validationIssues()
            if let destDir, issues.isEmpty {
                for (index, item) in plan.items.enumerated() {
                    if !Task.isCancelled {
                        progress?(DropRecipeRunProgress(completed: index, total: total, currentFilename: item.sourceName))
                        await beforeEachItem?(item)
                    }
                    if Task.isCancelled {
                        if item.isReady {
                            wasCancelled = true
                            reports[index] = report(for: item, status: .cancelled)
                        }
                        continue
                    }
                    if item.isReady {
                        try await journal?.storage.checkpoint(batchID: batchID, itemID: item.id, status: .inProgress)
                        let result = processOne(item: item, recipe: recipe, destDir: destDir,
                                                destinationIdentity: plan.destinationIdentity,
                                                requireReviewedName: plan.part != nil)
                        if case .succeeded(let publishedURL, _, _) = result.status {
                            await journal?.afterPublishBeforeReceipt?(item, publishedURL)
                        }
                        if case .cancelled = result.status { wasCancelled = true }
                        do {
                            try await journal?.storage.checkpoint(batchID: batchID, itemID: item.id, status: result.status,
                                                                  outputIdentity: result.outputIdentity)
                            reports[index] = result
                        } catch {
                            // Keep published bytes, but don't claim success without a receipt.
                            reports[index] = report(for: item, status: .unconfirmed)
                            throw error
                        }
                    }
                    progress?(DropRecipeRunProgress(completed: index + 1, total: total, currentFilename: item.sourceName))
                }
            } else {
                let reason = issues.first?.message ?? L10n.s("Recipe configuration is not valid.")
                for (index, item) in plan.items.enumerated() where item.isReady {
                    reports[index] = report(for: item, status: .failed(reason: reason))
                }
            }
        } catch {
            if let journal {
                let snapshot = await journal.storage.abandon(batchID: batchID)
                let errorKey = (error as? DropRecipeDraftError)?.messageKey
                    ?? (error as? DropRecipeHistoryStorage.Failure ?? .write).key
                await journal.onHistoryChange?(.init(snapshot: snapshot, errorKey: errorKey), true)
            }
            return summary()
        }

        let final = summary()
        if let journal, let batch = DropRecipeBatchRecord(summary: final) {
            let outcome = await journal.storage.finish(batch.summarizingSkips(skipsToSummarize),
                                                       afterArchiveCommit: journal.afterArchiveCommit)
            await journal.onHistoryChange?(outcome, false)
        }
        return final
    }

    private static func report(for item: DropRecipePlanItem, status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
        DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName,
                             sourceIdentity: item.input.capturedIdentity, status: status)
    }

    private static func processOne(item: DropRecipePlanItem, recipe: DropRecipe, destDir: URL,
                                   destinationIdentity: String?, requireReviewedName: Bool) -> DropRecipeItemReport {
        let sourceIdentity = item.input.capturedIdentity
        if Task.isCancelled {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .cancelled)
        }

        // Revalidate destination right before writing.
        if let destIssue = DropRecipeFS.validateDestination(path: destDir.path) {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .failed(reason: destIssue.message))
        }
        if let destinationIdentity, FileIdentity.matches(destinationIdentity, destDir) != true {
            return report(for: item, status: .failed(reason: DropRecipe.ValidationIssue.destinationIdentityUnverified.message))
        }

        // Revalidate input symlink & captured FileIdentity at point of use.
        let sourceURL = item.input.url
        if DropRecipeFS.isSymbolicLink(path: sourceURL.path) {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("Symbolic links are skipped for safety.")))
        }
        guard let expectedID = sourceIdentity,
              FileIdentity.matches(expectedID, sourceURL) == true else {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("Input file moved or changed before running.")))
        }

        let ext = recipe.outputFormat.fileExtension
        let tempURL = destDir.appendingPathComponent(".droppy-recipe-tmp-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let size: (width: Int, height: Int)
        do {
            size = try ImageTransform.renderResized(
                from: sourceURL,
                to: tempURL,
                maxEdge: recipe.maxEdge,
                format: recipe.outputFormat,
                quality: recipe.quality
            )
        } catch let error as TransformError {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: error.localizedDescription))
        } catch {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("The image couldn’t be converted.")))
        }

        if Task.isCancelled {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .cancelled)
        }
        if let destinationIdentity, FileIdentity.matches(destinationIdentity, destDir) != true {
            return report(for: item, status: .failed(reason: DropRecipe.ValidationIssue.destinationIdentityUnverified.message))
        }

        guard !DropRecipeFS.isSymbolicLink(path: sourceURL.path), FileIdentity.matches(expectedID, sourceURL) == true else {
            return report(for: item, status: .failed(reason: L10n.s("Input file moved or changed before running.")))
        }

        let reviewedURL: URL?
        if requireReviewedName, case .ready(_, let url, _) = item.outcome {
            reviewedURL = url
        } else {
            reviewedURL = nil
        }
        // An approved part must not silently publish under a different name.
        let stem = DropRecipePlanner.outputStem(for: sourceURL, suffix: recipe.suffix)
        let outputIdentity = FileIdentity.current(for: tempURL)
        if requireReviewedName, outputIdentity.map(FileIdentity.isStable) != true {
            return report(for: item, status: .failed(reason: DropRecipeSkipReason.unverifiedIdentity.message))
        }
        guard let finalURL = placeAtomically(tempURL: tempURL, in: destDir, stem: stem, ext: ext, reviewedURL: reviewedURL) else {
            let reason = reviewedURL.map { DropRecipeFS.entryExists(path: $0.path) } == true
                ? L10n.s("The reviewed output name is now occupied. Preview Retry Failed to check new names.")
                : L10n.s("Couldn’t write output to the destination folder.")
            return report(for: item, status: .failed(reason: reason))
        }

        return DropRecipeItemReport(
            id: item.id,
            sourceURL: sourceURL,
            sourceName: item.sourceName,
            sourceIdentity: sourceIdentity,
            outputIdentity: outputIdentity,
            status: .succeeded(outputURL: finalURL, width: size.width, height: size.height)
        )
    }

    private static func placeAtomically(tempURL: URL, in destDir: URL, stem: String, ext: String, reviewedURL: URL?) -> URL? {
        for number in 1...(reviewedURL == nil ? 10_000 : 1) {
            let filename = number == 1 ? "\(stem).\(ext)" : "\(stem)-\(number).\(ext)"
            let candidate = reviewedURL ?? destDir.appendingPathComponent(filename)
            if link(tempURL.path, candidate.path) == 0 {
                return candidate
            }
            let code = errno
            if code == EEXIST {
                continue
            }
            if code == ENOTSUP || code == EXDEV {
                if !DropRecipeFS.entryExists(path: candidate.path) {
                    do {
                        try FileManager.default.moveItem(at: tempURL, to: candidate)
                        return candidate
                    } catch {
                        return nil
                    }
                }
                continue
            }
            return nil
        }
        return nil
    }
}

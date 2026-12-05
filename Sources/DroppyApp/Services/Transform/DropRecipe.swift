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

    init(id: UUID = UUID(), url: URL, capturedIdentity: String? = nil) {
        self.id = id
        self.url = url.standardizedFileURL
        self.capturedIdentity = capturedIdentity
    }

    static func stage(_ urls: [URL]) -> [DropRecipeInput] {
        urls.filter(\.isFileURL).map { raw in
            let std = raw.standardizedFileURL
            let identity = DropRecipeFS.isSymbolicLink(path: std.path) ? nil : FileIdentity.current(for: std)
            return DropRecipeInput(url: std, capturedIdentity: identity)
        }
    }
}

struct DropRecipePlanItem: Identifiable, Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case ready(proposedFilename: String, destinationURL: URL, collisionRenamed: Bool)
        case unsupported(reason: String)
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
    let recipe: DropRecipe
    let validationIssues: [DropRecipe.ValidationIssue]
    let items: [DropRecipePlanItem]

    var readyCount: Int { items.filter(\.isReady).count }
    var collisionCount: Int { items.filter(\.isCollisionRenamed).count }
    var unsupportedCount: Int { items.count - readyCount }
    var canRun: Bool { validationIssues.isEmpty && readyCount > 0 }
}

enum DropRecipePlanner {
    private static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg"]

    /// Builds a deterministic dry-run preview without modifying any files.
    static func plan(recipe: DropRecipe, inputs: [DropRecipeInput]) -> DropRecipePlan {
        let issues = recipe.validationIssues()
        let destDir = recipe.destinationURL
        let ext = recipe.outputFormat.fileExtension
        var reservedLower = Set<String>()

        let planned: [DropRecipePlanItem] = inputs.map { input in
            let name = input.url.lastPathComponent
            if let reason = unsupportedReason(for: input) {
                return DropRecipePlanItem(id: input.id, input: input, sourceName: name, outcome: .unsupported(reason: reason))
            }
            let stem = outputStem(for: input.url, suffix: recipe.suffix)
            let allocation = allocateFilename(stem: stem, ext: ext, in: destDir, reservedLower: &reservedLower)
            let targetURL = (destDir ?? input.url.deletingLastPathComponent()).appendingPathComponent(allocation.filename)
            return DropRecipePlanItem(
                id: input.id,
                input: input,
                sourceName: name,
                outcome: .ready(proposedFilename: allocation.filename, destinationURL: targetURL, collisionRenamed: allocation.renamed)
            )
        }

        return DropRecipePlan(recipe: recipe, validationIssues: issues, items: planned)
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
        var number = 1
        while true {
            let candidate = number == 1 ? "\(stem).\(ext)" : "\(stem)-\(number).\(ext)"
            let lower = candidate.lowercased()
            let existsOnDisk = directory.map { DropRecipeFS.entryExists(path: $0.appendingPathComponent(candidate).path) } ?? false
            if !reservedLower.contains(lower) && !existsOnDisk {
                reservedLower.insert(lower)
                return (candidate, number > 1)
            }
            number += 1
        }
    }

    static func unsupportedReason(for input: DropRecipeInput) -> String? {
        let path = input.url.path
        if DropRecipeFS.isSymbolicLink(path: path) {
            return L10n.s("Symbolic links are skipped for safety.")
        }
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return L10n.s("File no longer exists.")
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFDIR {
            return L10n.s("Folders aren’t supported by image recipes.")
        }
        if kind != S_IFREG {
            return L10n.s("Only regular PNG and JPEG files are supported.")
        }
        let ext = input.url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            return L10n.s("Only PNG and JPEG images are supported.")
        }
        guard input.capturedIdentity != nil else {
            return L10n.s("File identity couldn’t be verified.")
        }
        return nil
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
    let reports: [DropRecipeItemReport]
    let wasCancelled: Bool
    let finishedAt: Date

    init(
        id: UUID = UUID(),
        recipeID: UUID? = nil,
        recipeName: String,
        recipeSnapshot: DropRecipe? = nil,
        destinationURL: URL?,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool,
        finishedAt: Date = Date()
    ) {
        self.id = id
        self.recipeID = recipeID ?? recipeSnapshot?.id
        self.recipeName = recipeName
        self.recipeSnapshot = recipeSnapshot
        self.destinationURL = destinationURL
        self.reports = reports
        self.wasCancelled = wasCancelled
        self.finishedAt = finishedAt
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
}

enum DropRecipeRunner {
    struct JournalHooks: Sendable {
        let batchID: UUID
        let storage: DropRecipeHistoryStorage
        let onCheckpoint: (@Sendable ([DropRecipeBatchRecord], DropRecipeHistoryStorage.SaveResult) -> Void)?
        let afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)?

        init(
            batchID: UUID = UUID(),
            storage: DropRecipeHistoryStorage,
            onCheckpoint: (@Sendable ([DropRecipeBatchRecord], DropRecipeHistoryStorage.SaveResult) -> Void)? = nil,
            afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)? = nil
        ) {
            self.batchID = batchID
            self.storage = storage
            self.onCheckpoint = onCheckpoint
            self.afterPublishBeforeReceipt = afterPublishBeforeReceipt
        }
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
        let historyStorage = journal?.storage
        let onCheckpoint = journal?.onCheckpoint
        let afterPublishBeforeReceipt = journal?.afterPublishBeforeReceipt
        let recipe = plan.recipe
        func persist(_ currentReports: [DropRecipeItemReport], state: DropRecipeBatchRecord.CompletionState, wasCancelled: Bool) {
            guard let historyStorage else { return }
            let record = DropRecipeBatchRecord(
                id: batchID,
                finishedAt: Date(),
                recipe: recipe,
                reports: currentReports,
                wasCancelled: wasCancelled,
                completionState: state
            )
            let outcome = historyStorage.upsert(record)
            onCheckpoint?(outcome.batches, outcome.result)
        }

        let issues = recipe.validationIssues()
        guard issues.isEmpty, let destDir = recipe.destinationURL else {
            let reason = issues.first?.message ?? L10n.s("Recipe configuration is not valid.")
            let reports = plan.items.map {
                DropRecipeItemReport(
                    id: $0.id,
                    sourceURL: $0.input.url,
                    sourceName: $0.sourceName,
                    sourceIdentity: $0.input.capturedIdentity,
                    status: .failed(reason: reason)
                )
            }
            persist(reports, state: .completed, wasCancelled: false)
            return DropRecipeSummary(
                id: batchID,
                recipeID: recipe.id,
                recipeName: recipe.name,
                recipeSnapshot: recipe,
                destinationURL: recipe.destinationURL,
                reports: reports,
                wasCancelled: false
            )
        }

        let total = plan.items.count
        var reports: [DropRecipeItemReport] = plan.items.map { item in
            switch item.outcome {
            case .unsupported(let reason):
                return DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .skipped(reason: reason)
                )
            case .ready:
                return DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .notAttempted
                )
            }
        }
        var wasCancelled = false

        // Initial durable checkpoint before any item begins.
        persist(reports, state: .inProgress, wasCancelled: false)

        for (index, item) in plan.items.enumerated() {
            if Task.isCancelled {
                wasCancelled = true
                reports[index] = DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .cancelled
                )
                continue
            }

            progress?(DropRecipeRunProgress(completed: index, total: total, currentFilename: item.sourceName))
            if let beforeEachItem {
                await beforeEachItem(item)
            }
            if Task.isCancelled {
                wasCancelled = true
                reports[index] = DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .cancelled
                )
                continue
            }

            switch item.outcome {
            case .unsupported(let reason):
                reports[index] = DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .skipped(reason: reason)
                )
            case .ready:
                // Write-ahead intent BEFORE rendering or publishing an output file.
                reports[index] = DropRecipeItemReport(
                    id: item.id,
                    sourceURL: item.input.url,
                    sourceName: item.sourceName,
                    sourceIdentity: item.input.capturedIdentity,
                    status: .inProgress
                )
                persist(reports, state: .inProgress, wasCancelled: false)

                let report = processOne(item: item, recipe: recipe, destDir: destDir)
                if case .succeeded(let publishedURL, _, _) = report.status, let afterPublishBeforeReceipt {
                    await afterPublishBeforeReceipt(item, publishedURL)
                }
                if case .cancelled = report.status { wasCancelled = true }
                reports[index] = report
                // Durable outcome receipt written AFTER publish (with outputIdentity).
                persist(reports, state: .inProgress, wasCancelled: false)
            }
            progress?(DropRecipeRunProgress(completed: index + 1, total: total, currentFilename: item.sourceName))
        }

        let finalState: DropRecipeBatchRecord.CompletionState = wasCancelled ? .cancelled : .completed
        persist(reports, state: finalState, wasCancelled: wasCancelled)

        return DropRecipeSummary(
            id: batchID,
            recipeID: recipe.id,
            recipeName: recipe.name,
            recipeSnapshot: recipe,
            destinationURL: destDir,
            reports: reports,
            wasCancelled: wasCancelled
        )
    }

    private static func processOne(item: DropRecipePlanItem, recipe: DropRecipe, destDir: URL) -> DropRecipeItemReport {
        let sourceIdentity = item.input.capturedIdentity
        if Task.isCancelled {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .cancelled)
        }

        // Revalidate destination right before writing.
        if let destIssue = DropRecipeFS.validateDestination(path: destDir.path) {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .failed(reason: destIssue.message))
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

        // Atomic never-overwrite placement via POSIX link(2) (fails atomically with
        // EEXIST if any file, folder, or symlink occupies the candidate path).
        let stem = DropRecipePlanner.outputStem(for: sourceURL, suffix: recipe.suffix)
        guard let finalURL = placeAtomically(tempURL: tempURL, in: destDir, stem: stem, ext: ext) else {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("Couldn’t write output to the destination folder.")))
        }

        let outputIdentity = FileIdentity.current(for: finalURL)
        return DropRecipeItemReport(
            id: item.id,
            sourceURL: sourceURL,
            sourceName: item.sourceName,
            sourceIdentity: sourceIdentity,
            outputIdentity: outputIdentity,
            status: .succeeded(outputURL: finalURL, width: size.width, height: size.height)
        )
    }

    private static func placeAtomically(tempURL: URL, in destDir: URL, stem: String, ext: String) -> URL? {
        for number in 1...10_000 {
            let filename = number == 1 ? "\(stem).\(ext)" : "\(stem)-\(number).\(ext)"
            let candidate = destDir.appendingPathComponent(filename)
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

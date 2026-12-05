import Darwin
import Foundation

/// Persisted snapshot of one completed, cancelled, in-progress, or interrupted
/// Drop Recipe batch, stored locally in private `0600` JSON under
/// `Application Support/<bundle id>/DropRecipes`.
struct DropRecipeBatchRecord: Identifiable, Codable, Equatable, Sendable {
    enum CompletionState: String, Codable, Equatable, Sendable {
        case completed
        case cancelled
        /// Persisted during an active run; normalized to `.interrupted` if found
        /// on disk on a subsequent launch after a quit or crash.
        case inProgress
        case interrupted
    }

    let id: UUID
    let finishedAt: Date
    /// Immutable recipe snapshot that actually ran for this batch.
    let recipe: DropRecipe
    let reports: [DropRecipeItemReport]
    let wasCancelled: Bool
    let completionState: CompletionState

    private enum CodingKeys: String, CodingKey {
        case id, finishedAt, recipe, reports, wasCancelled, completionState
    }

    init(
        id: UUID = UUID(),
        finishedAt: Date = Date(),
        recipe: DropRecipe,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool,
        completionState: CompletionState? = nil
    ) {
        self.id = id
        self.finishedAt = finishedAt
        self.recipe = recipe
        self.reports = reports
        self.wasCancelled = wasCancelled
        self.completionState = completionState ?? (wasCancelled ? .cancelled : .completed)
    }

    init?(summary: DropRecipeSummary) {
        guard let snapshot = summary.recipeSnapshot else { return nil }
        self.id = summary.id
        self.finishedAt = summary.finishedAt
        self.recipe = snapshot
        self.reports = summary.reports
        self.wasCancelled = summary.wasCancelled
        self.completionState = summary.wasCancelled ? .cancelled : .completed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        finishedAt = try c.decode(Date.self, forKey: .finishedAt)
        recipe = try c.decode(DropRecipe.self, forKey: .recipe)
        reports = try c.decode([DropRecipeItemReport].self, forKey: .reports)
        wasCancelled = try c.decode(Bool.self, forKey: .wasCancelled)
        // Backward-compatible with schema v1 records that predate `completionState`.
        completionState = try c.decodeIfPresent(CompletionState.self, forKey: .completionState)
            ?? (wasCancelled ? .cancelled : .completed)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(finishedAt, forKey: .finishedAt)
        try c.encode(recipe, forKey: .recipe)
        try c.encode(reports, forKey: .reports)
        try c.encode(wasCancelled, forKey: .wasCancelled)
        try c.encode(completionState, forKey: .completionState)
    }

    /// Converts an `.inProgress` journal record found on disk after a quit or
    /// crash into an honest `.interrupted` record: any item that was mid-flight
    /// without a durable receipt becomes `.unconfirmed` (never claimed as
    /// succeeded/failed and never offered for implicit retry).
    func normalizedForRelaunch() -> DropRecipeBatchRecord {
        guard completionState == .inProgress else { return self }
        let normalizedReports = reports.map { report -> DropRecipeItemReport in
            if case .inProgress = report.status {
                return DropRecipeItemReport(
                    id: report.id,
                    sourceURL: report.sourceURL,
                    sourceName: report.sourceName,
                    sourceIdentity: report.sourceIdentity,
                    outputIdentity: nil,
                    status: .unconfirmed
                )
            }
            return report
        }
        return DropRecipeBatchRecord(
            id: id,
            finishedAt: finishedAt,
            recipe: recipe,
            reports: normalizedReports,
            wasCancelled: false,
            completionState: .interrupted
        )
    }

    var isInterrupted: Bool { completionState == .interrupted }

    var succeededReports: [DropRecipeItemReport] {
        reports.filter { if case .succeeded = $0.status { return true }; return false }
    }

    var failedReports: [DropRecipeItemReport] {
        reports.filter { if case .failed = $0.status { return true }; return false }
    }

    var notAttemptedReports: [DropRecipeItemReport] {
        reports.filter { if case .notAttempted = $0.status { return true }; return false }
    }

    var unconfirmedReports: [DropRecipeItemReport] {
        reports.filter {
            switch $0.status {
            case .unconfirmed, .inProgress: return true
            default: return false
            }
        }
    }

    var succeededCount: Int { succeededReports.count }
    var failedCount: Int { failedReports.count }
    var skippedCount: Int {
        reports.filter { if case .skipped = $0.status { return true }; return false }.count
    }
    var cancelledCount: Int {
        reports.filter { if case .cancelled = $0.status { return true }; return false }.count
    }
    var notAttemptedCount: Int { notAttemptedReports.count }
    var unconfirmedCount: Int { unconfirmedReports.count }
    var totalCount: Int { reports.count }
}

/// Live on-disk identity verification for persisted batch sources and outputs.
/// Never called during ordinary `MenuBarPopupView` open/render — only on
/// explicit user inspection, Reveal, Preview Retry Failed, or Preview Remaining.
enum DropRecipeHistoryVerification {
    enum FileStatus: Equatable, Sendable {
        case verified(URL)
        case missing
        case replaced
        case unverifiable

        var isVerified: Bool {
            if case .verified = self { return true }
            return false
        }
    }

    struct OutputRevealCheck: Equatable, Sendable {
        let verifiedURLs: [URL]
        let missingCount: Int
        let replacedCount: Int
        let unverifiableCount: Int

        var totalSucceeded: Int { verifiedURLs.count + missingCount + replacedCount + unverifiableCount }
        var unverifiedCount: Int { missingCount + replacedCount + unverifiableCount }
    }

    struct SourceCandidate: Identifiable, Equatable, Sendable {
        let id: UUID
        let sourceURL: URL
        let sourceName: String
        let detail: String?
        let status: FileStatus
    }

    struct FailedRetryInspection: Equatable, Sendable {
        let batchID: UUID
        let recipe: DropRecipe
        let eligibleInputs: [DropRecipeInput]
        let excluded: [SourceCandidate]
        let totalFailedCount: Int

        var missingCount: Int { excluded.filter { $0.status == .missing }.count }
        var replacedCount: Int { excluded.filter { $0.status == .replaced }.count }
        var unverifiableCount: Int { excluded.filter { $0.status == .unverifiable }.count }
    }

    /// Inspection result for explicitly previewing ONLY verified `.notAttempted`
    /// items from an `.interrupted` batch. `.unconfirmed` items (stopped mid-file
    /// or after publish before receipt) are always excluded and reported
    /// separately so they are never implicitly re-run or claimed as succeeded.
    struct RemainderInspection: Equatable, Sendable {
        let batchID: UUID
        let recipe: DropRecipe
        let eligibleInputs: [DropRecipeInput]
        let excludedNotAttempted: [SourceCandidate]
        let unconfirmedNames: [String]
        let totalNotAttemptedCount: Int
        let destinationIssues: [DropRecipe.ValidationIssue]

        var missingCount: Int { excludedNotAttempted.filter { $0.status == .missing }.count }
        var replacedCount: Int { excludedNotAttempted.filter { $0.status == .replaced }.count }
        var unverifiableCount: Int { excludedNotAttempted.filter { $0.status == .unverifiable }.count }
        var unconfirmedCount: Int { unconfirmedNames.count }
    }

    struct BatchLiveSnapshot: Equatable, Sendable {
        let outputStatuses: [UUID: FileStatus]
        let failedSourceStatuses: [UUID: FileStatus]
        let notAttemptedSourceStatuses: [UUID: FileStatus]
    }

    /// Revalidates one recorded file against its captured `FileIdentity`,
    /// rejecting symlinks and same-path impostors.
    static func verifyFile(url: URL, expectedIdentity: String?) -> FileStatus {
        let std = url.standardizedFileURL
        guard DropRecipeFS.entryExists(path: std.path) else {
            return .missing
        }
        if DropRecipeFS.isSymbolicLink(path: std.path) {
            return .replaced
        }
        guard let expected = expectedIdentity, FileIdentity.isStable(expected) else {
            return .unverifiable
        }
        switch FileIdentity.matches(expected, std) {
        case true:
            return .verified(std)
        case false:
            return .replaced
        case nil:
            return .unverifiable
        }
    }

    /// Revalidates every durably recorded `.succeeded` output in `reports` right
    /// before Reveal. Missing, replaced, unverifiable, or `.unconfirmed` items
    /// are never returned.
    static func checkOutputs(for reports: [DropRecipeItemReport]) -> OutputRevealCheck {
        var verified: [URL] = []
        var missing = 0
        var replaced = 0
        var unverifiable = 0

        for report in reports {
            guard case .succeeded(let url, _, _) = report.status else { continue }
            switch verifyFile(url: url, expectedIdentity: report.outputIdentity) {
            case .verified(let okURL):
                verified.append(okURL)
            case .missing:
                missing += 1
            case .replaced:
                replaced += 1
            case .unverifiable:
                unverifiable += 1
            }
        }
        return OutputRevealCheck(
            verifiedURLs: verified,
            missingCount: missing,
            replacedCount: replaced,
            unverifiableCount: unverifiable
        )
    }

    /// Inspects ONLY `.failed` reports in `batch` to prepare an explicit retry.
    /// Never includes `.succeeded`, `.skipped`, `.cancelled`, `.notAttempted`,
    /// or `.unconfirmed` items, and never silently rebinds impostors.
    static func inspectFailedRetry(for batch: DropRecipeBatchRecord) -> FailedRetryInspection {
        var eligible: [DropRecipeInput] = []
        var excluded: [SourceCandidate] = []
        var totalFailed = 0

        for report in batch.reports {
            guard case .failed(let reason) = report.status else { continue }
            totalFailed += 1
            let status = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
            switch status {
            case .verified(let okURL):
                eligible.append(DropRecipeInput(url: okURL, capturedIdentity: report.sourceIdentity))
            case .missing, .replaced, .unverifiable:
                excluded.append(SourceCandidate(
                    id: report.id,
                    sourceURL: report.sourceURL,
                    sourceName: report.sourceName,
                    detail: reason,
                    status: status
                ))
            }
        }

        return FailedRetryInspection(
            batchID: batch.id,
            recipe: batch.recipe,
            eligibleInputs: eligible,
            excluded: excluded,
            totalFailedCount: totalFailed
        )
    }

    /// Inspects ONLY `.notAttempted` reports from an `.interrupted` batch to
    /// prepare an explicit remainder preview. `.unconfirmed` items are always
    /// excluded and reported separately, and destination validity is checked
    /// without silently relinking moved destinations.
    static func inspectRemainder(for batch: DropRecipeBatchRecord) -> RemainderInspection {
        var eligible: [DropRecipeInput] = []
        var excluded: [SourceCandidate] = []
        var unconfirmedNames: [String] = []
        var totalNotAttempted = 0

        for report in batch.reports {
            switch report.status {
            case .notAttempted:
                totalNotAttempted += 1
                let status = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
                switch status {
                case .verified(let okURL):
                    eligible.append(DropRecipeInput(url: okURL, capturedIdentity: report.sourceIdentity))
                case .missing, .replaced, .unverifiable:
                    excluded.append(SourceCandidate(
                        id: report.id,
                        sourceURL: report.sourceURL,
                        sourceName: report.sourceName,
                        detail: nil,
                        status: status
                    ))
                }
            case .unconfirmed, .inProgress:
                unconfirmedNames.append(report.sourceName)
            case .succeeded, .failed, .skipped, .cancelled:
                break
            }
        }

        return RemainderInspection(
            batchID: batch.id,
            recipe: batch.recipe,
            eligibleInputs: eligible,
            excludedNotAttempted: excluded,
            unconfirmedNames: unconfirmedNames,
            totalNotAttemptedCount: totalNotAttempted,
            destinationIssues: batch.recipe.validationIssues()
        )
    }

    /// On-demand per-file inspection for an expanded Recent Batch card.
    static func inspectBatch(_ batch: DropRecipeBatchRecord) -> BatchLiveSnapshot {
        var outputs: [UUID: FileStatus] = [:]
        var failedSources: [UUID: FileStatus] = [:]
        var notAttemptedSources: [UUID: FileStatus] = [:]
        for report in batch.reports {
            switch report.status {
            case .succeeded(let url, _, _):
                outputs[report.id] = verifyFile(url: url, expectedIdentity: report.outputIdentity)
            case .failed:
                failedSources[report.id] = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
            case .notAttempted:
                notAttemptedSources[report.id] = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
            case .skipped, .cancelled, .unconfirmed, .inProgress:
                break
            }
        }
        return BatchLiveSnapshot(
            outputStatuses: outputs,
            failedSourceStatuses: failedSources,
            notAttemptedSourceStatuses: notAttemptedSources
        )
    }
}

/// Low-level atomic JSON persistence shared between `DropRecipeHistoryStore`
/// and background per-item journal checkpoints inside `DropRecipeRunner`.
/// Serializes disk writes with an internal lock so durable receipts land
/// synchronously before the runner advances to the next item.
final class DropRecipeHistoryStorage: @unchecked Sendable {
    struct Envelope: Codable {
        let schemaVersion: Int
        let batches: [DropRecipeBatchRecord]
    }

    struct LossyEnvelope: Decodable {
        let schemaVersion: Int
        let batches: [LossyRecord]
    }

    struct LossyRecord: Decodable {
        let value: DropRecipeBatchRecord?
        init(from decoder: Decoder) throws {
            value = try? DropRecipeBatchRecord(from: decoder)
        }
    }

    struct LoadOutcome: Sendable {
        let batches: [DropRecipeBatchRecord]
        let loadWarning: String?
        let normalizedInterrupted: Bool
    }

    enum SaveResult: Equatable, Sendable {
        case saved
        case failed(String)

        var errorMessage: String? {
            if case .failed(let msg) = self { return msg }
            return nil
        }
    }

    let fileURL: URL
    private let lock = NSLock()

    init(fileURL: URL) {
        self.fileURL = fileURL.standardizedFileURL
    }

    func load() -> LoadOutcome {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private func loadLocked() -> LoadOutcome {
        var st = stat()
        guard lstat(fileURL.path, &st) == 0 else {
            return LoadOutcome(batches: [], loadWarning: nil, normalizedInterrupted: false)
        }
        let kind = st.st_mode & S_IFMT
        guard kind == S_IFREG else {
            return LoadOutcome(batches: [], loadWarning: L10n.s("Recent batch history couldn’t be read."), normalizedInterrupted: false)
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            return LoadOutcome(batches: [], loadWarning: L10n.s("Recent batch history couldn’t be read."), normalizedInterrupted: false)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(LossyEnvelope.self, from: data),
              decoded.schemaVersion == DropRecipeHistoryStore.currentSchemaVersion else {
            return LoadOutcome(
                batches: [],
                loadWarning: L10n.s("Recent batch history couldn’t be read. New batches will start fresh."),
                normalizedInterrupted: false
            )
        }

        let valid = decoded.batches.compactMap(\.value).filter { record in
            !record.recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && DropRecipe.maxEdgeRange.contains(record.recipe.maxEdge)
                && !record.recipe.quality.isNaN
                && DropRecipe.qualityRange.contains(record.recipe.quality)
                && DropRecipe.isSafeSuffix(record.recipe.suffix)
        }
        let warning: String? = valid.count != decoded.batches.count
            ? L10n.s("Some malformed batch history entries were skipped.")
            : nil

        var sawInProgress = false
        let normalized = valid.map { record -> DropRecipeBatchRecord in
            if record.completionState == .inProgress { sawInProgress = true }
            return record.normalizedForRelaunch()
        }

        let sorted = normalized.sorted { $0.finishedAt > $1.finishedAt }
        let bounded = Array(sorted.prefix(DropRecipeHistoryStore.maxBatches)).map(clampReports)
        return LoadOutcome(batches: bounded, loadWarning: warning, normalizedInterrupted: sawInProgress)
    }

    func save(_ batches: [DropRecipeBatchRecord]) -> SaveResult {
        lock.lock()
        defer { lock.unlock() }
        return saveLocked(batches)
    }

    /// Atomically upserts one batch record into the persisted history file.
    /// Used by `DropRecipeRunner` checkpoints so each per-file receipt is
    /// durably persisted before advancing.
    func upsert(_ batch: DropRecipeBatchRecord) -> (batches: [DropRecipeBatchRecord], result: SaveResult) {
        lock.lock()
        defer { lock.unlock() }
        var current = loadLocked().batches
        let clamped = clampReports(batch)
        current.removeAll { $0.id == clamped.id }
        current.insert(clamped, at: 0)
        if current.count > DropRecipeHistoryStore.maxBatches {
            current = Array(current.prefix(DropRecipeHistoryStore.maxBatches))
        }
        let result = saveLocked(current)
        return (current, result)
    }

    private func clampReports(_ record: DropRecipeBatchRecord) -> DropRecipeBatchRecord {
        guard record.reports.count > DropRecipeHistoryStore.maxReportsPerBatch else { return record }
        return DropRecipeBatchRecord(
            id: record.id,
            finishedAt: record.finishedAt,
            recipe: record.recipe,
            reports: Array(record.reports.prefix(DropRecipeHistoryStore.maxReportsPerBatch)),
            wasCancelled: record.wasCancelled,
            completionState: record.completionState
        )
    }

    private func saveLocked(_ batches: [DropRecipeBatchRecord]) -> SaveResult {
        let dir = fileURL.deletingLastPathComponent()
        var dirSt = stat()
        if lstat(dir.path, &dirSt) == 0 {
            let dirKind = dirSt.st_mode & S_IFMT
            if dirKind == S_IFLNK {
                return .failed(L10n.s("Batch history couldn’t be saved because its folder is a symbolic link."))
            }
            if dirKind != S_IFDIR || access(dir.path, W_OK | X_OK) != 0 {
                return .failed(L10n.s("Batch history couldn’t be saved to disk. Recovery after quit isn’t available for this run."))
            }
        } else {
            do {
                try FileManager.default.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                chmod(dir.path, 0o700)
            } catch {
                return .failed(L10n.s("Batch history couldn’t be saved to disk. Recovery after quit isn’t available for this run."))
            }
        }

        // Never follow a symlink at the history file path.
        var st = stat()
        if lstat(fileURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            return .failed(L10n.s("Batch history couldn’t be saved because the history file is a symbolic link."))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let envelope = Envelope(schemaVersion: DropRecipeHistoryStore.currentSchemaVersion, batches: batches)
        guard let data = try? encoder.encode(envelope) else {
            return .failed(L10n.s("Batch history couldn’t be encoded for saving."))
        }
        do {
            try data.write(to: fileURL, options: .atomic)
            chmod(fileURL.path, 0o600)
            return .saved
        } catch {
            return .failed(L10n.s("Batch history couldn’t be saved to disk. Recovery after quit isn’t available for this run."))
        }
    }
}

/// Bounded, private, local-only versioned persistence for Recent Batches.
/// Loads lazily on `ensureLoaded()` so ordinary `MenuBarPopupView` open never
/// touches disk. Clearing history deletes only metadata records — never user
/// source or output files.
@MainActor
final class DropRecipeHistoryStore: ObservableObject {
    static let shared = DropRecipeHistoryStore()
    nonisolated static let currentSchemaVersion = 1
    nonisolated static let maxBatches = 20
    nonisolated static let maxReportsPerBatch = 500

    @Published private(set) var batches: [DropRecipeBatchRecord] = []
    @Published private(set) var loadWarning: String?
    /// Set explicitly when saving history/checkpoint state fails on disk so the
    /// UI never falsely promises crash recovery.
    @Published private(set) var persistenceError: String?

    let fileURL: URL
    let storage: DropRecipeHistoryStorage
    private(set) var isLoaded = false

    static func defaultFileURL(applicationSupport: URL = AppRuntime.applicationSupport) -> URL {
        if !AppRuntime.isIsolated, NSClassFromString("XCTestCase") != nil {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
                .appendingPathComponent("DropRecipes", isDirectory: true)
                .appendingPathComponent("recent-batches.v1.json", isDirectory: false)
        }
        return applicationSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.febose.droppy", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json", isDirectory: false)
    }

    init(fileURL: URL? = nil) {
        let resolved = (fileURL ?? Self.defaultFileURL()).standardizedFileURL
        self.fileURL = resolved
        self.storage = DropRecipeHistoryStorage(fileURL: resolved)
    }

    /// Loads persisted batch history on first access. Safe against missing
    /// files, symlinks, malformed JSON, unknown schema versions, and partial
    /// record corruption. Any `.inProgress` batch left on disk from an earlier
    /// quit/crash is surfaced honestly as `.interrupted`.
    func ensureLoaded() {
        guard !isLoaded else { return }
        reloadFromDisk()
    }

    func reloadFromDisk() {
        isLoaded = true
        let outcome = storage.load()
        batches = outcome.batches
        loadWarning = outcome.loadWarning
        if outcome.normalizedInterrupted {
            // Best-effort persist normalized `.interrupted` state; report if write fails.
            let result = storage.save(batches)
            persistenceError = result.errorMessage
        }
    }

    /// Updates in-memory state from a synchronous off-main journal checkpoint.
    func applyCheckpoint(batches updated: [DropRecipeBatchRecord], saveResult: DropRecipeHistoryStorage.SaveResult) {
        isLoaded = true
        batches = updated
        if case .saved = saveResult {
            persistenceError = nil
            loadWarning = nil
        } else {
            persistenceError = saveResult.errorMessage
        }
    }

    @discardableResult
    func record(_ batch: DropRecipeBatchRecord) -> DropRecipeHistoryStorage.SaveResult {
        let outcome = storage.upsert(batch)
        applyCheckpoint(batches: outcome.batches, saveResult: outcome.result)
        return outcome.result
    }

    /// Removes one batch metadata record without touching any files on disk.
    func remove(id: UUID) {
        ensureLoaded()
        let before = batches.count
        batches.removeAll { $0.id == id }
        guard batches.count != before else { return }
        let result = storage.save(batches)
        persistenceError = result.errorMessage
    }

    /// Clears all persisted batch metadata without touching any files on disk.
    func clearAll() {
        ensureLoaded()
        batches = []
        loadWarning = nil
        let result = storage.save(batches)
        persistenceError = result.errorMessage
    }
}

import CryptoKit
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
    let destinationIdentity: String?
    /// Nil in older archives, which did not record whether reports were clipped.
    let inputCount: Int?
    /// Counts of known skips without individual rows, keyed by a locale-independent reason.
    let summarizedSkips: [DropRecipeSkipReason: Int]?
    /// Ready files outside this approved part. No paths or recovery state are stored for them.
    let unapprovedReadyCount: Int?
    /// Archive id of the first batch of the user-approved multipart job this
    /// record continues, or nil for standalone batches and first parts. Only
    /// set through the durable draft/transfer handoff of an approved part —
    /// never inferred from recipe, date, or filenames.
    let jobID: UUID?
    /// Approved position within the job: the root is implicitly 1 and each
    /// continuation carries its own index (2, 3, …) persisted through the same
    /// durable handoff. Archived `finishedAt` has only second precision, so
    /// this is the only trustworthy continuation order. Nil for roots and for
    /// continuations approved before the index existed — those stay ordered
    /// by timestamp and honestly ambiguous on same-second ties.
    let jobPartIndex: Int?

    private enum CodingKeys: String, CodingKey {
        case id, finishedAt, recipe, reports, wasCancelled, completionState, destinationIdentity, inputCount, summarizedSkips, unapprovedReadyCount, jobID, jobPartIndex
    }

    init(
        id: UUID = UUID(),
        finishedAt: Date = Date(),
        recipe: DropRecipe,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool,
        completionState: CompletionState? = nil,
        destinationIdentity: String? = nil,
        inputCount: Int? = nil,
        summarizedSkips: [DropRecipeSkipReason: Int]? = nil,
        unapprovedReadyCount: Int? = nil,
        jobID: UUID? = nil,
        jobPartIndex: Int? = nil
    ) {
        self.id = id
        self.finishedAt = finishedAt
        self.recipe = recipe
        self.reports = reports
        self.wasCancelled = wasCancelled
        self.completionState = completionState ?? (wasCancelled ? .cancelled : .completed)
        self.destinationIdentity = destinationIdentity
        self.inputCount = inputCount
        self.summarizedSkips = summarizedSkips
        self.unapprovedReadyCount = unapprovedReadyCount
        self.jobID = jobID
        self.jobPartIndex = jobPartIndex
    }

    init?(summary: DropRecipeSummary) {
        guard let snapshot = summary.recipeSnapshot else { return nil }
        self.init(id: summary.id, finishedAt: summary.finishedAt, recipe: snapshot, reports: summary.reports,
                  wasCancelled: summary.wasCancelled, destinationIdentity: summary.destinationIdentity,
                  inputCount: summary.reports.count, unapprovedReadyCount: summary.unapprovedReadyCount,
                  jobID: summary.jobID, jobPartIndex: summary.jobPartIndex)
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
        destinationIdentity = try c.decodeIfPresent(String.self, forKey: .destinationIdentity)
        inputCount = try c.decodeIfPresent(Int.self, forKey: .inputCount)
        summarizedSkips = try c.decodeIfPresent([DropRecipeSkipReason: Int].self, forKey: .summarizedSkips)
        unapprovedReadyCount = try c.decodeIfPresent(Int.self, forKey: .unapprovedReadyCount)
        jobID = try c.decodeIfPresent(UUID.self, forKey: .jobID)
        jobPartIndex = try c.decodeIfPresent(Int.self, forKey: .jobPartIndex)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(finishedAt, forKey: .finishedAt)
        try c.encode(recipe, forKey: .recipe)
        try c.encode(reports, forKey: .reports)
        try c.encode(wasCancelled, forKey: .wasCancelled)
        try c.encode(completionState, forKey: .completionState)
        try c.encodeIfPresent(destinationIdentity, forKey: .destinationIdentity)
        try c.encodeIfPresent(inputCount, forKey: .inputCount)
        try c.encodeIfPresent(summarizedSkips, forKey: .summarizedSkips)
        try c.encodeIfPresent(unapprovedReadyCount, forKey: .unapprovedReadyCount)
        try c.encodeIfPresent(jobID, forKey: .jobID)
        try c.encodeIfPresent(jobPartIndex, forKey: .jobPartIndex)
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
            completionState: .interrupted,
            destinationIdentity: destinationIdentity,
            inputCount: inputCount,
            summarizedSkips: summarizedSkips,
            unapprovedReadyCount: unapprovedReadyCount,
            jobID: jobID,
            jobPartIndex: jobPartIndex
        )
    }

    func summarizingSkips(_ counts: [DropRecipeSkipReason: Int]) -> Self {
        guard !counts.isEmpty else { return self }
        return Self(id: id, finishedAt: finishedAt, recipe: recipe, reports: reports.filter { !$0.status.isSkipped },
                    wasCancelled: wasCancelled, completionState: completionState,
                    destinationIdentity: destinationIdentity, inputCount: inputCount ?? reports.count,
                    summarizedSkips: counts, unapprovedReadyCount: unapprovedReadyCount, jobID: jobID,
                    jobPartIndex: jobPartIndex)
    }

    var omittedReportCount: Int { max(inputCount ?? reports.count, reports.count) - reports.count }
    var summarizedSkipCount: Int { summarizedSkips == nil ? 0 : omittedReportCount }
    var unknownReportCount: Int { omittedReportCount - summarizedSkipCount }
    var mayBeLegacyTruncated: Bool { inputCount == nil && reports.count == DropRecipeHistoryStore.maxReportsPerBatch }

    var hasValidCoverage: Bool {
        guard inputCount.map({ $0 >= reports.count }) != false,
              unapprovedReadyCount.map({ $0 >= 0 }) != false else { return false }
        guard let summarizedSkips else { return true }
        var remaining = omittedReportCount
        guard remaining > 0, !reports.contains(where: { $0.status.isSkipped }) else { return false }
        for count in summarizedSkips.values {
            guard count > 0, count <= remaining else { return false }
            remaining -= count
        }
        return remaining == 0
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
        reports.filter { $0.status.isSkipped }.count + summarizedSkipCount
    }
    var cancelledCount: Int {
        reports.filter { if case .cancelled = $0.status { return true }; return false }.count
    }
    var notAttemptedCount: Int { notAttemptedReports.count }
    var unconfirmedCount: Int { unconfirmedReports.count }
    var totalCount: Int { reports.count + summarizedSkipCount }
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
    @Published private(set) var isLoaded = false
    @Published private(set) var isEditing = false
    @Published private(set) var runError: String?
    @Published private(set) var editError: String?
    var persistenceError: String? { runError ?? editError }
    /// Monotonic storage generation of the currently applied archive snapshot.
    /// Read only at explicit action time; ordinary menu rendering never needs it.
    var archiveRevision: Int { revision }

    let fileURL: URL
    let storage: DropRecipeHistoryStorage
    private var revision = -1
    private var loadingTask: Task<DropRecipeHistoryStorage.Snapshot, Never>?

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

    convenience init(fileURL: URL? = nil) {
        self.init(storage: DropRecipeHistoryStorage(fileURL: fileURL ?? Self.defaultFileURL()))
    }

    init(storage: DropRecipeHistoryStorage) {
        self.fileURL = storage.fileURL
        self.storage = storage
    }

    func ensureLoaded() async {
        guard !isLoaded else { return }
        if let loadingTask {
            apply(await loadingTask.value)
            return
        }
        let task = Task { await storage.load() }
        loadingTask = task
        let snapshot = await task.value
        loadingTask = nil
        apply(snapshot)
    }

    func apply(_ snapshot: DropRecipeHistoryStorage.Snapshot) {
        // A suspended first read can return after a newer Clear or commit.
        guard snapshot.revision > revision else { return }
        revision = snapshot.revision
        batches = snapshot.batches
        loadWarning = snapshot.warningKey.map(L10n.s)
        isLoaded = true
    }

    func setRunError(_ message: String?) {
        runError = message
    }

    func remove(id: UUID) async {
        guard !isEditing else { return }
        isEditing = true
        defer { isEditing = false }
        let outcome = await storage.remove(id: id)
        apply(outcome.snapshot)
        editError = outcome.errorKey.map(L10n.s)
    }

    func clearAll() async {
        guard !isEditing else { return }
        isEditing = true
        defer { isEditing = false }
        let outcome = await storage.clearAll()
        apply(outcome.snapshot)
        editError = outcome.errorKey.map(L10n.s)
    }
}

import Darwin
import Foundation

/// Persisted snapshot of one completed or cancelled Drop Recipe batch, stored
/// locally in private `0600` JSON under `Application Support/<bundle id>/DropRecipes`.
struct DropRecipeBatchRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let finishedAt: Date
    /// Immutable recipe snapshot that actually ran for this batch.
    let recipe: DropRecipe
    let reports: [DropRecipeItemReport]
    let wasCancelled: Bool

    init(
        id: UUID = UUID(),
        finishedAt: Date = Date(),
        recipe: DropRecipe,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool
    ) {
        self.id = id
        self.finishedAt = finishedAt
        self.recipe = recipe
        self.reports = reports
        self.wasCancelled = wasCancelled
    }

    init?(summary: DropRecipeSummary) {
        guard let snapshot = summary.recipeSnapshot else { return nil }
        self.id = summary.id
        self.finishedAt = summary.finishedAt
        self.recipe = snapshot
        self.reports = summary.reports
        self.wasCancelled = summary.wasCancelled
    }

    var succeededReports: [DropRecipeItemReport] {
        reports.filter { if case .succeeded = $0.status { return true }; return false }
    }

    var failedReports: [DropRecipeItemReport] {
        reports.filter { if case .failed = $0.status { return true }; return false }
    }

    var succeededCount: Int { succeededReports.count }
    var failedCount: Int { failedReports.count }
    var skippedCount: Int {
        reports.filter { if case .skipped = $0.status { return true }; return false }.count
    }
    var cancelledCount: Int {
        reports.filter { if case .cancelled = $0.status { return true }; return false }.count
    }
    var totalCount: Int { reports.count }
}

/// Live on-disk identity verification for persisted batch sources and outputs.
/// Never called during ordinary `MenuBarPopupView` open/render — only on
/// explicit user inspection, Reveal, or Preview Retry Failed.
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

    struct FailedRetryCandidate: Identifiable, Equatable, Sendable {
        let id: UUID
        let sourceURL: URL
        let sourceName: String
        let originalReason: String
        let status: FileStatus
    }

    struct FailedRetryInspection: Equatable, Sendable {
        let batchID: UUID
        let recipe: DropRecipe
        let eligibleInputs: [DropRecipeInput]
        let excluded: [FailedRetryCandidate]
        let totalFailedCount: Int

        var missingCount: Int {
            excluded.filter { $0.status == .missing }.count
        }
        var replacedCount: Int {
            excluded.filter { $0.status == .replaced }.count
        }
        var unverifiableCount: Int {
            excluded.filter { $0.status == .unverifiable }.count
        }
    }

    struct BatchLiveSnapshot: Equatable, Sendable {
        let outputStatuses: [UUID: FileStatus]
        let failedSourceStatuses: [UUID: FileStatus]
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

    /// Revalidates every `.succeeded` output in `reports` right before Reveal.
    /// Missing, replaced, or unverifiable outputs are never returned.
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
    /// Never includes `.succeeded`, `.skipped`, or `.cancelled` files, and
    /// never silently rebinds a missing or replaced same-path impostor.
    static func inspectFailedRetry(for batch: DropRecipeBatchRecord) -> FailedRetryInspection {
        var eligible: [DropRecipeInput] = []
        var excluded: [FailedRetryCandidate] = []
        var totalFailed = 0

        for report in batch.reports {
            guard case .failed(let reason) = report.status else { continue }
            totalFailed += 1
            let status = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
            switch status {
            case .verified(let okURL):
                // Preserve the exact originally captured FileIdentity so
                // DropRecipeRunner revalidates it again at point of use.
                eligible.append(DropRecipeInput(url: okURL, capturedIdentity: report.sourceIdentity))
            case .missing, .replaced, .unverifiable:
                excluded.append(FailedRetryCandidate(
                    id: report.id,
                    sourceURL: report.sourceURL,
                    sourceName: report.sourceName,
                    originalReason: reason,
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

    /// On-demand per-file inspection for an expanded Recent Batch card.
    static func inspectBatch(_ batch: DropRecipeBatchRecord) -> BatchLiveSnapshot {
        var outputs: [UUID: FileStatus] = [:]
        var failedSources: [UUID: FileStatus] = [:]
        for report in batch.reports {
            switch report.status {
            case .succeeded(let url, _, _):
                outputs[report.id] = verifyFile(url: url, expectedIdentity: report.outputIdentity)
            case .failed:
                failedSources[report.id] = verifyFile(url: report.sourceURL, expectedIdentity: report.sourceIdentity)
            case .skipped, .cancelled:
                break
            }
        }
        return BatchLiveSnapshot(outputStatuses: outputs, failedSourceStatuses: failedSources)
    }
}

/// Bounded, private, local-only versioned persistence for Recent Batches.
/// Loads lazily on `ensureLoaded()` so ordinary `MenuBarPopupView` open never
/// touches disk. Clearing history deletes only metadata records — never user
/// source or output files.
@MainActor
final class DropRecipeHistoryStore: ObservableObject {
    static let shared = DropRecipeHistoryStore()
    static let currentSchemaVersion = 1
    static let maxBatches = 20
    static let maxReportsPerBatch = 500

    @Published private(set) var batches: [DropRecipeBatchRecord] = []
    @Published private(set) var loadWarning: String?

    let fileURL: URL
    private var isLoaded = false

    private struct Envelope: Codable {
        let schemaVersion: Int
        let batches: [DropRecipeBatchRecord]
    }

    private struct LossyEnvelope: Decodable {
        let schemaVersion: Int
        let batches: [LossyRecord]
    }

    private struct LossyRecord: Decodable {
        let value: DropRecipeBatchRecord?
        init(from decoder: Decoder) throws {
            value = try? DropRecipeBatchRecord(from: decoder)
        }
    }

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
        self.fileURL = (fileURL ?? Self.defaultFileURL()).standardizedFileURL
    }

    /// Loads persisted batch history on first access. Safe against missing
    /// files, symlinks, malformed JSON, unknown schema versions, and partial
    /// record corruption.
    func ensureLoaded() {
        guard !isLoaded else { return }
        isLoaded = true
        reloadFromDisk()
    }

    func reloadFromDisk() {
        isLoaded = true
        loadWarning = nil

        var st = stat()
        guard lstat(fileURL.path, &st) == 0 else {
            batches = []
            return
        }
        let kind = st.st_mode & S_IFMT
        guard kind == S_IFREG else {
            batches = []
            loadWarning = L10n.s("Recent batch history couldn’t be read.")
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            batches = []
            loadWarning = L10n.s("Recent batch history couldn’t be read.")
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(LossyEnvelope.self, from: data),
              decoded.schemaVersion == Self.currentSchemaVersion else {
            batches = []
            loadWarning = L10n.s("Recent batch history couldn’t be read. New batches will start fresh.")
            return
        }

        let valid = decoded.batches.compactMap(\.value).filter { record in
            !record.recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && DropRecipe.maxEdgeRange.contains(record.recipe.maxEdge)
                && !record.recipe.quality.isNaN
                && DropRecipe.qualityRange.contains(record.recipe.quality)
                && DropRecipe.isSafeSuffix(record.recipe.suffix)
        }
        if valid.count != decoded.batches.count {
            loadWarning = L10n.s("Some malformed batch history entries were skipped.")
        }

        let sorted = valid.sorted { $0.finishedAt > $1.finishedAt }
        batches = Array(sorted.prefix(Self.maxBatches)).map { record in
            if record.reports.count > Self.maxReportsPerBatch {
                return DropRecipeBatchRecord(
                    id: record.id,
                    finishedAt: record.finishedAt,
                    recipe: record.recipe,
                    reports: Array(record.reports.prefix(Self.maxReportsPerBatch)),
                    wasCancelled: record.wasCancelled
                )
            }
            return record
        }
    }

    func record(_ batch: DropRecipeBatchRecord) {
        ensureLoaded()
        let clamped = batch.reports.count > Self.maxReportsPerBatch
            ? DropRecipeBatchRecord(
                id: batch.id,
                finishedAt: batch.finishedAt,
                recipe: batch.recipe,
                reports: Array(batch.reports.prefix(Self.maxReportsPerBatch)),
                wasCancelled: batch.wasCancelled
            )
            : batch
        batches.removeAll { $0.id == clamped.id }
        batches.insert(clamped, at: 0)
        if batches.count > Self.maxBatches {
            batches = Array(batches.prefix(Self.maxBatches))
        }
        save()
    }

    /// Removes one batch metadata record without touching any files on disk.
    func remove(id: UUID) {
        ensureLoaded()
        let before = batches.count
        batches.removeAll { $0.id == id }
        guard batches.count != before else { return }
        save()
    }

    /// Clears all persisted batch metadata without touching any files on disk.
    func clearAll() {
        ensureLoaded()
        batches = []
        loadWarning = nil
        save()
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            chmod(dir.path, 0o700)
        } catch {
            return
        }

        // Never follow a symlink at the history file path.
        var st = stat()
        if lstat(fileURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            return
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let envelope = Envelope(schemaVersion: Self.currentSchemaVersion, batches: batches)
        guard let data = try? encoder.encode(envelope) else { return }
        do {
            try data.write(to: fileURL, options: .atomic)
            chmod(fileURL.path, 0o600)
            loadWarning = nil
        } catch {
            return
        }
    }
}

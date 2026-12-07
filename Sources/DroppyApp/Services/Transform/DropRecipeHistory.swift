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

/// Snapshot-only search over the already loaded Recent archive. This model
/// deliberately performs no filesystem work: names are clues for the user,
/// while every action revalidates identity at the point of use.
enum DropRecipeRecentSearchFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case completed
    case failed
    case unconfirmed
    case pending
}

enum DropRecipeRecentSearchOutcome: Equatable, Sendable {
    case completed
    case failed
    case unconfirmed
    case pending
    case skipped
    case cancelled

    init(_ status: DropRecipeItemReport.Status) {
        switch status {
        case .succeeded: self = .completed
        case .failed: self = .failed
        case .unconfirmed, .inProgress: self = .unconfirmed
        case .notAttempted: self = .pending
        case .skipped: self = .skipped
        case .cancelled: self = .cancelled
        }
    }

    var isIncludedInAll: Bool { true }

    func matches(_ filter: DropRecipeRecentSearchFilter) -> Bool {
        switch (filter, self) {
        case (.all, _): return true
        case (.completed, .completed), (.failed, .failed),
             (.unconfirmed, .unconfirmed), (.pending, .pending): return true
        default: return false
        }
    }
}

struct DropRecipeRecentSearchMatch: Identifiable, Equatable, Sendable {
    let batchID: UUID
    let report: DropRecipeItemReport
    let outcome: DropRecipeRecentSearchOutcome
    let outputName: String?
    let matchedOutput: Bool

    var id: String { "\(batchID.uuidString)-\(report.id.uuidString)" }
}

struct DropRecipeRecentSearchGroup: Identifiable, Equatable, Sendable {
    let batch: DropRecipeBatchRecord
    var matches: [DropRecipeRecentSearchMatch]
    let totalMatchCount: Int

    var id: UUID { batch.id }
}

struct DropRecipeRecentSearchResults: Equatable, Sendable {
    let groups: [DropRecipeRecentSearchGroup]
    let totalMatchCount: Int
    let shownMatchCount: Int
    let hasLegacyOmissionsInMatches: Bool
    let hasLegacyOmissionsInSnapshot: Bool

    var omittedMatchCount: Int { totalMatchCount - shownMatchCount }
}

/// Name-normalized, in-memory projection of one immutable Recent snapshot.
/// It is built only when search is explicitly opened (or the open snapshot is
/// replaced) and is discarded with that view state; it is not a persisted index.
struct DropRecipeRecentSearchSnapshot: Sendable {
    struct Row: Sendable {
        let report: DropRecipeItemReport
        let outcome: DropRecipeRecentSearchOutcome
        let outputName: String?
        let normalizedSource: String
        let normalizedOutput: String?
    }

    struct BatchRows: Sendable {
        let batch: DropRecipeBatchRecord
        let rows: [Row]
    }

    let batches: [DropRecipeBatchRecord]
    let rowGroups: [BatchRows]
    let hasLegacyOmissionsInSnapshot: Bool

    init(batches: [DropRecipeBatchRecord]) {
        self.batches = batches
        self.rowGroups = batches.map { batch in
            BatchRows(batch: batch, rows: batch.reports.map { report in
                var outputName: String?
                if case .succeeded(let url, _, _) = report.status {
                    outputName = url.lastPathComponent
                }
                return Row(
                    report: report,
                    outcome: DropRecipeRecentSearchOutcome(report.status),
                    outputName: outputName,
                    normalizedSource: DropRecipeRecentSearch.normalize(report.sourceName),
                    normalizedOutput: outputName.map(DropRecipeRecentSearch.normalize)
                )
            })
        }
        self.hasLegacyOmissionsInSnapshot = batches.contains(where: DropRecipeRecentSearch.hasLegacyOmissions)
    }

    func search(
        query: String,
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = DropRecipeRecentSearch.maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        let needle = DropRecipeRecentSearch.normalize(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else {
            return DropRecipeRecentSearchResults(groups: [], totalMatchCount: 0, shownMatchCount: 0,
                hasLegacyOmissionsInMatches: false,
                hasLegacyOmissionsInSnapshot: hasLegacyOmissionsInSnapshot)
        }
        return collect(needle: needle, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches)
    }

    /// Job-results browsing: every retained row of the scoped batches, still
    /// outcome-filterable and display-bounded, still no filesystem work.
    func browse(
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = DropRecipeRecentSearch.maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        collect(needle: nil, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches)
    }

    private func collect(
        needle: String?,
        filter: DropRecipeRecentSearchFilter,
        maximumDisplayedMatches: Int
    ) -> DropRecipeRecentSearchResults {
        var total = 0
        var shown = 0
        var totalByBatch: [UUID: Int] = [:]
        var matchesByBatch: [UUID: [DropRecipeRecentSearchMatch]] = [:]
        var orderedIDs: [UUID] = []

        for group in rowGroups {
            var batchMatchCount = 0
            for row in group.rows where row.outcome.matches(filter) {
                let matched: Bool
                var matchedOutput = false
                if let needle {
                    let sourceMatches = row.normalizedSource.range(of: needle, options: .literal) != nil
                    matchedOutput = row.normalizedOutput?.range(of: needle, options: .literal) != nil
                    matched = sourceMatches || matchedOutput
                } else {
                    matched = true
                }
                guard matched else { continue }
                total += 1
                batchMatchCount += 1
                if shown < maximumDisplayedMatches {
                    shown += 1
                    matchesByBatch[group.batch.id, default: []].append(DropRecipeRecentSearchMatch(
                        batchID: group.batch.id, report: row.report, outcome: row.outcome,
                        outputName: row.outputName, matchedOutput: matchedOutput
                    ))
                }
            }
            if batchMatchCount > 0 {
                totalByBatch[group.batch.id] = batchMatchCount
                orderedIDs.append(group.batch.id)
            }
        }

        let groups = orderedIDs.compactMap { id -> DropRecipeRecentSearchGroup? in
            guard let group = rowGroups.first(where: { $0.batch.id == id }),
                  let matches = matchesByBatch[id], !matches.isEmpty else { return nil }
            return DropRecipeRecentSearchGroup(batch: group.batch, matches: matches,
                                               totalMatchCount: totalByBatch[id] ?? matches.count)
        }
        return DropRecipeRecentSearchResults(groups: groups, totalMatchCount: total, shownMatchCount: shown,
            hasLegacyOmissionsInMatches: groups.contains { DropRecipeRecentSearch.hasLegacyOmissions($0.batch) },
            hasLegacyOmissionsInSnapshot: hasLegacyOmissionsInSnapshot)
    }
}

/// Bounded content evidence for one reviewed output, captured off the main
/// actor when the user reviews it and compared again at the publication
/// boundary. A stable file identity (volume + file number) cannot notice an
/// ordinary editor rewriting a file in place, because neither the volume nor
/// the file number changes. The signet therefore records size, modification
/// time and a digest of bounded head/tail windows — never more than 128 KiB
/// per file per capture, no matter how large the output is.
///
/// Honest limits: this is review evidence, not archival byte identity. An
/// edit confined to the unsampled middle of a very large file that also
/// preserves size and modification time is outside what a bounded read can
/// promise, as is any legacy row without a captured signet. Nothing here is
/// computed for idle, notch, menu or search traffic — only when a review is
/// open or an approval is being validated.
struct DropRecipeOutputSignet: Equatable, Hashable, Sendable, Codable {
    let size: UInt64
    let modificationNanoseconds: Int64
    let sampleDigest: String

    private static let window = 64 * 1024

    /// Captures the signet for the file at `url`; nil when the file cannot be
    /// statted or read. Synchronous and bounded: callers run it off the main
    /// actor, and total bytes read never exceed twice `window`.
    static func capture(for url: URL) -> DropRecipeOutputSignet? {
        let fresh = URL(fileURLWithPath: url.path)
        guard let values = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, let modified = values.contentModificationDate else {
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: fresh) else { return nil }
        defer { try? handle.close() }
        var digest = SHA256()
        let sizeBytes = withUnsafeBytes(of: UInt64(size).bigEndian) { Data($0) }
        digest.update(data: sizeBytes)
        let total = UInt64(size)
        let headLength = min(total, UInt64(window))
        if headLength > 0 {
            guard let head = try? handle.read(upToCount: Int(headLength)), head.count == Int(headLength) else { return nil }
            digest.update(data: head)
        }
        if total > UInt64(window) {
            let tailOffset = total > UInt64(window) * 2 ? total - UInt64(window) : UInt64(window)
            let tailLength = total - tailOffset
            if tailLength > 0 {
                do {
                    try handle.seek(toOffset: tailOffset)
                    guard let tail = try handle.read(upToCount: Int(tailLength)), tail.count == Int(tailLength) else { return nil }
                    digest.update(data: tail)
                } catch { return nil }
            }
        }
        let hex = digest.finalize().map { String(format: "%02x", $0) }.joined()
        return DropRecipeOutputSignet(
            size: total,
            modificationNanoseconds: Int64((modified.timeIntervalSince1970 * 1_000_000_000).rounded()),
            sampleDigest: hex
        )
    }
}

/// One intentional selection of a completed output row in Find in Recent.
/// The embedded batch/report snapshots are clues from the row the user saw;
/// publication never trusts them. At the Basket boundary both are resolved
/// again, exactly, against the then-current archive generation.
struct DropRecipeRecentOutputSelection: Equatable, Hashable, Sendable {
    let batchID: UUID
    let reportID: UUID
    let archiveRevision: Int
    let batch: DropRecipeBatchRecord
    let report: DropRecipeItemReport

    /// Content evidence captured when this row was reviewed. Nil only for
    /// selections reconstructed outside the review surface; publication still
    /// applies every identity check to those, but cannot promise anything
    /// about intervening in-place edits for them.
    let signet: DropRecipeOutputSignet?
    /// True for rows that passed through the deliberate review surface. When
    /// it is set and `signet` is nil, the capture genuinely failed — the file
    /// was unreadable or gone while the user reviewed it — and publication
    /// must fail closed instead of falling back to identity-only copying.
    /// Legacy/externally constructed selections leave it false and keep the
    /// previous identity-only behavior, which promises nothing more.
    let evidenceRequired: Bool

    init(batch: DropRecipeBatchRecord, report: DropRecipeItemReport, archiveRevision: Int,
         signet: DropRecipeOutputSignet? = nil, evidenceRequired: Bool = false) {
        self.batchID = batch.id
        self.reportID = report.id
        self.archiveRevision = archiveRevision
        self.batch = batch
        self.report = report
        self.signet = signet
        self.evidenceRequired = evidenceRequired
    }

    /// The same selection marked as needing review evidence, without any I/O.
    func requiringEvidence() -> DropRecipeRecentOutputSelection {
        guard !evidenceRequired else { return self }
        return DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: archiveRevision,
                                               signet: signet, evidenceRequired: true)
    }

    /// The same selection carrying freshly captured content evidence.
    /// Synchronous and bounded — run off the main actor in production. When
    /// capture fails the token still requires evidence, so the failure stays
    /// pinned to the row instead of degrading into the legacy path.
    func withCapturedSignet() -> DropRecipeRecentOutputSelection {
        guard case .succeeded(let url, _, _) = report.status else {
            return requiringEvidence()
        }
        return DropRecipeRecentOutputSelection(batch: batch, report: report,
                                               archiveRevision: archiveRevision,
                                               signet: DropRecipeOutputSignet.capture(for: url),
                                               evidenceRequired: true)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.batchID == rhs.batchID && lhs.reportID == rhs.reportID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(batchID)
        hasher.combine(reportID)
    }

    /// Returns the row only when the current archive still contains exactly
    /// the batch and report the user selected. Clear, replacement, or a stale
    /// suspended write therefore cannot turn the token into a different file.
    static func resolve(_ selection: Self, in batches: [DropRecipeBatchRecord])
        -> (batch: DropRecipeBatchRecord, report: DropRecipeItemReport)? {
        guard let batch = batches.first(where: { $0.id == selection.batchID }),
              batch == selection.batch,
              let report = batch.reports.first(where: { $0.id == selection.reportID }),
              report == selection.report else { return nil }
        return (batch, report)
    }
}

enum DropRecipeRecentSearch {
    /// Bounded row construction keeps broad queries responsive in the narrow
    /// runner. The exact omitted count is shown so matches are never silently
    /// discarded; the user can narrow the query or outcome to reach them.
    static let maximumDisplayedMatches = 200

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func search(
        batches: [DropRecipeBatchRecord],
        query: String,
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        DropRecipeRecentSearchSnapshot(batches: batches).search(
            query: query, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches
        )
    }

    static func hasLegacyOmissions(_ batch: DropRecipeBatchRecord) -> Bool {
        batch.unknownReportCount > 0 || batch.mayBeLegacyTruncated
    }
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

        var destinationIssues = batch.recipe.validationIssues()
        if destinationIssues.isEmpty,
           !DropRecipeFS.matchesDestination(batch.recipe.destinationURL, expected: batch.destinationIdentity) {
            destinationIssues = [.destinationIdentityUnverified]
        }
        return RemainderInspection(
            batchID: batch.id,
            recipe: batch.recipe,
            eligibleInputs: eligible,
            excludedNotAttempted: excluded,
            unconfirmedNames: unconfirmedNames,
            totalNotAttemptedCount: totalNotAttempted,
            destinationIssues: destinationIssues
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

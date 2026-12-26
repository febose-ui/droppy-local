import CryptoKit
import Foundation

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
              values.isRegularFile == true, let size = values.fileSize, size >= 0,
              let modified = values.contentModificationDate else {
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
            modificationNanoseconds: Self.nanoseconds(for: modified),
            sampleDigest: hex
        )
    }

    /// Converts a modification date to Unix nanoseconds without trapping on
    /// extreme/corrupt file timestamps outside Int64 nanosecond range (~1677–2262).
    static func nanoseconds(for date: Date) -> Int64 {
        let raw = date.timeIntervalSince1970 * 1_000_000_000
        guard raw.isFinite else { return 0 }
        // Double(Int64.max) rounds up to 2^63, which still traps Int64(_:);
        // keep strictly below 2^63 using Double(Int64.max - 1024).
        let bound = Double(Int64.max - 1024)
        if raw >= bound { return Int64.max }
        if raw <= -bound { return Int64.min }
        return Int64(raw.rounded())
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

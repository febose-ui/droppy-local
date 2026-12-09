import AppKit
import Foundation

/// Combined receipt over the archived parts of one user-approved multipart
/// job. Membership comes only from persisted `jobID` provenance written by the
/// durable draft/transfer part handoff — never inferred from recipe names,
/// dates, or filenames — so unrelated same-recipe batches and jobs approved
/// before provenance existed remain single receipts.
struct DropRecipeJobReceipt: Equatable, Sendable {
    /// One archived part with its receipt rows re-keyed for the whole job and
    /// duplicate basenames disambiguated without exposing parent paths.
    struct Part: Equatable, Sendable {
        /// Approved part position when coverage is assessable (root 1,
        /// continuations their persisted `jobPartIndex` — gaps stay absent);
        /// otherwise the 1-based retained-order position, the only honest
        /// numbering legacy records support.
        let index: Int
        let receipt: DropRecipeBatchReceipt
        let rows: [DropRecipeBatchReceipt.Row]
    }

    /// Resolves the canonical root-first member list for `batch` inside
    /// `batches`, or nil when no provable job exists. `batch` may be the root
    /// or any continuation member; a dangling `jobID` (root removed from
    /// Recent) resolves to nil so the member stays an honest single receipt.
    static func members(for batch: DropRecipeBatchRecord,
                        in batches: [DropRecipeBatchRecord]) -> [DropRecipeBatchRecord]? {
        let root: DropRecipeBatchRecord
        if let jobID = batch.jobID {
            guard let found = batches.first(where: { $0.id == jobID }), found.jobID == nil else { return nil }
            root = found
        } else {
            root = batch
        }
        let continuations = batches.filter { $0.jobID == root.id }
        guard !continuations.isEmpty else { return nil }
        let ordered: [DropRecipeBatchRecord]
        let indices = continuations.compactMap(\.jobPartIndex)
        if indices.count == continuations.count, Set(indices).count == indices.count {
            // Every continuation carries its approved position through the
            // durable handoff — the only order immune to same-second
            // finishedAt ties.
            ordered = continuations.sorted {
                ($0.jobPartIndex!, $0.id.uuidString) < ($1.jobPartIndex!, $1.id.uuidString)
            }
        } else {
            // Legacy records have no persisted sequence: timestamp order is
            // the best available and orderingProven reports any same-second
            // tie honestly instead of guessing a terminal part.
            ordered = continuations.sorted {
                ($0.finishedAt, $0.id.uuidString) < ($1.finishedAt, $1.id.uuidString)
            }
        }
        return [root] + ordered
    }

    /// What removing one archive entry does to proven job linkage — resolved
    /// from archive records alone. Saved drafts/transfers are never touched by
    /// history removal; the session checks them separately for the lone-root
    /// shortcut case.
    struct RemovalImpact: Equatable, Sendable {
        /// Canonical job members including this entry; nil when the entry
        /// reaches no provable job (single batch, lone root, or a dangling
        /// link whose root already left Recent).
        let members: [DropRecipeBatchRecord]?
        /// Whether this entry anchors the job (root position).
        let isRoot: Bool
        /// Persisted approved position for continuations; nil for roots and
        /// legacy records that predate indexing.
        let partIndex: Int?
    }

    /// Classifies a Recent-card removal. Only `members != nil` means the entry
    /// belongs to a provable multipart job — anything else deletes like an
    /// ordinary single batch unless a proven saved remainder says otherwise.
    static func removalImpact(for batch: DropRecipeBatchRecord,
                              in batches: [DropRecipeBatchRecord]) -> RemovalImpact {
        guard let members = members(for: batch, in: batches) else {
            return RemovalImpact(members: nil, isRoot: batch.jobID == nil,
                                 partIndex: batch.jobPartIndex)
        }
        return RemovalImpact(members: members,
                             isRoot: members.first?.id == batch.id,
                             partIndex: batch.jobPartIndex)
    }

    /// Approved continuation positions (2,3,…) provably absent from retained
    /// history — only assessable when every continuation carries a unique
    /// persisted `jobPartIndex`: index K proves parts 2…K-1 were approved, so
    /// gaps below the highest retained index are real absences. Nil when
    /// coverage can't be assessed at all (legacy, mixed, or corrupt indices).
    static func missingPartIndices(_ members: [DropRecipeBatchRecord]) -> [Int]? {
        coverage(of: members).missing
    }

    /// Whether retained records provably include the job's terminal approved
    /// part. The highest retained index is terminal only when it deferred no
    /// ready files and queued no cancelled retries — anything else means a
    /// later part could exist (approved then removed, or remainder never
    /// approved) and the tail stays honestly unknown.
    static func terminalCoverageProven(_ members: [DropRecipeBatchRecord]) -> Bool {
        coverage(of: members).terminalProven
    }

    /// Full coverage: assessable indices, no proven gaps, and the terminal
    /// part retained. A "complete" claim requires this — order alone is not
    /// coverage, and genuinely unknown history is never called complete.
    static func coverageProven(_ members: [DropRecipeBatchRecord]) -> Bool {
        let state = coverage(of: members)
        return state.missing?.isEmpty == true && state.terminalProven
    }

    private struct Coverage: Equatable {
        var missing: [Int]?
        var terminalProven: Bool
    }

    private static func coverage(of members: [DropRecipeBatchRecord]) -> Coverage {
        let continuations = Array(members.dropFirst())
        let indices = continuations.compactMap(\.jobPartIndex)
        guard !continuations.isEmpty,
              indices.count == continuations.count,
              Set(indices).count == indices.count,
              let maxIndex = indices.max(), maxIndex >= 2,
              indices.allSatisfy({ $0 >= 2 }),
              let terminal = continuations.first(where: { $0.jobPartIndex == maxIndex })
        else { return Coverage(missing: nil, terminalProven: false) }
        let missing = Set(2...maxIndex).subtracting(indices).sorted()
        // Deferred ready files or cancelled-for-retry items could each have
        // produced a successor part; only a part with neither is provably
        // terminal. A missing middle part doesn't change that proof.
        let proven = terminal.unapprovedReadyCount == 0 && terminal.cancelledCount == 0
        return Coverage(missing: missing, terminalProven: proven)
    }

    /// Whether the canonical member order is proven, not just deterministic.
    /// True when every continuation carries a unique persisted `jobPartIndex`,
    /// or when legacy records have no two continuations sharing a persisted
    /// second. Mixed or duplicate indices and same-second legacy ties are
    /// ambiguous: the terminal part — and therefore completion — cannot be
    /// proven, so the receipt reports honestly instead of guessing.
    static func orderingProven(_ members: [DropRecipeBatchRecord]) -> Bool {
        let continuations = Array(members.dropFirst())
        guard !continuations.isEmpty else { return true }
        let indices = continuations.compactMap(\.jobPartIndex)
        if indices.count == continuations.count {
            return Set(indices).count == indices.count
        }
        guard indices.isEmpty else { return false }
        var seenSeconds = Set<Int64>()
        return continuations.allSatisfy {
            seenSeconds.insert(Int64($0.finishedAt.timeIntervalSince1970)).inserted
        }
    }

    let jobID: UUID
    /// "complete" only when retained history provably covers every approved
    /// part and all retained parts completed cleanly; otherwise "incomplete".
    let status: String
    let partCount: Int
    /// Latest member finish time.
    let finishedAt: Date
    /// Root part's immutable recipe snapshot identity.
    let recipeID: UUID
    let recipeName: String
    let counts: DropRecipeBatchReceipt.Counts
    let parts: [Part]
    let warnings: [DropRecipeBatchReceipt.Warning]
    let checkedFiles: Bool
    let checkedAt: Date?
    let recordSource: String
    /// Whether retained records provably cover the whole approved job —
    /// contiguous indexed positions from the root plus the terminal part.
    let coverageProven: Bool
    /// Approved positions (2,3,…) provably absent from retained history;
    /// nil when coverage can't be assessed at all.
    let missingPartIndices: [Int]?

    init(members: [DropRecipeBatchRecord],
         liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot]? = nil,
         checkedAt: Date? = nil,
         recordSource: String = "batch_record") {
        precondition(!members.isEmpty)
        let root = members[0]
        jobID = root.id
        partCount = members.count
        finishedAt = members.map(\.finishedAt).max() ?? root.finishedAt
        recipeID = root.recipe.id
        recipeName = root.recipe.name

        var seenSources: [String: Int] = [:]
        var built: [Part] = []
        built.reserveCapacity(members.count)
        // Approved positions label parts only when every continuation carries
        // a unique persisted index; otherwise retained order is the honest
        // fallback and coverage warnings carry the uncertainty.
        let coverageAssessable = Self.missingPartIndices(members) != nil
        for (offset, batch) in members.enumerated() {
            let index = coverageAssessable ? (batch.jobPartIndex ?? 1) : offset + 1
            let receipt = DropRecipeBatchReceipt(
                batch: batch,
                liveSnapshot: liveSnapshots?[batch.id],
                checkedAt: checkedAt,
                recordSource: recordSource
            )
            let rows = DropRecipeBatchReceipt.rows(for: batch, liveSnapshot: liveSnapshots?[batch.id])
                .map { row -> DropRecipeBatchReceipt.Row in
                    let key = "p\(index)-\(row.key)"
                    var source = row.source
                    if row.kind == .file, !source.isEmpty {
                        let occurrence = (seenSources[source] ?? 0) + 1
                        seenSources[source] = occurrence
                        if occurrence > 1 { source = "\(source) (\(occurrence))" }
                    }
                    if row.key != key || source != row.source {
                        return DropRecipeBatchReceipt.Row(
                            kind: row.kind, key: key, source: source, output: row.output,
                            outcome: row.outcome, detail: row.detail, renamed: row.renamed,
                            count: row.count, verification: row.verification
                        )
                    }
                    return row
                }
            built.append(Part(index: index, receipt: receipt, rows: rows))
        }
        parts = built

        // Completion needs proven coverage, not just a clean-looking last
        // row: retained indexed parts must cover every approved position
        // contiguously and include the terminal part. Order alone is not
        // coverage — a removed middle or terminal part leaves partial
        // history that must never claim "complete".
        status = Self.isComplete(members) ? "complete" : "incomplete"
        counts = Self.counts(for: members)
        missingPartIndices = Self.missingPartIndices(members)
        coverageProven = Self.coverageProven(members)

        var collected: [DropRecipeBatchReceipt.Warning] = []
        var seenKeys = Set<String>()
        for warning in built.flatMap({ $0.receipt.warnings }) where seenKeys.insert(warning.key).inserted {
            collected.append(warning)
        }
        if !Self.isComplete(members) {
            collected.append(DropRecipeBatchReceipt.Warning(
                key: "job_incomplete",
                message: "This job did not finish cleanly: a part was cancelled or interrupted, ready files remain unapproved, or approved parts are missing from history."
            ))
        }
        if !Self.orderingProven(members) {
            collected.append(DropRecipeBatchReceipt.Warning(
                key: "job_order_ambiguous",
                message: "Droppy can't prove the order archived parts ran in, so it can't confirm whether the job finished cleanly."
            ))
        }
        if let missing = missingPartIndices, !missing.isEmpty {
            collected.append(DropRecipeBatchReceipt.Warning(
                key: "job_parts_missing",
                message: "\(missing.count) approved part(s) are missing from Recent history (positions \(missing.map(String.init).joined(separator: ", "))). Their files and outputs are not shown."
            ))
        }
        if !coverageProven {
            if missingPartIndices == nil {
                collected.append(DropRecipeBatchReceipt.Warning(
                    key: "job_coverage_unknown",
                    message: "These records don't carry approved part positions, so missing parts can't be detected. The job may not be complete."
                ))
            } else if !Self.terminalCoverageProven(members) {
                collected.append(DropRecipeBatchReceipt.Warning(
                    key: "job_tail_unproven",
                    message: "The last retained part still had unapproved ready files or retries, so later approved parts can't be ruled out."
                ))
            }
        }
        if liveSnapshots?.isEmpty != false {
            collected.append(DropRecipeBatchReceipt.Warning(
                key: "files_not_checked",
                message: "No current files were checked for this receipt. Archived outcomes are not proof that files still exist."
            ))
        }
        warnings = collected
        checkedFiles = liveSnapshots?.isEmpty == false
        self.checkedAt = checkedFiles ? checkedAt : nil
        self.recordSource = recordSource
    }

    /// "complete" only when retained history provably covers every approved
    /// part — contiguous indexed positions from the root through the retained
    /// terminal part — and every archived part completed cleanly.
    /// `coverageProven` already implies a proven unique-index order, so an
    /// unproven order or genuinely unknown coverage can never claim
    /// completion. Shared with the Recent job-results scope so both report
    /// identically.
    static func isComplete(_ members: [DropRecipeBatchRecord]) -> Bool {
        coverageProven(members)
            && members.allSatisfy { $0.completionState == .completed }
    }

    /// Aggregate counts across proven members. `unapprovedReady` is the last
    /// retained part's deferred count — meaningful only when the canonical
    /// order is proven; an unproven order makes it nil ("unknown") instead of
    /// a guessed terminal remainder. `inputCount` is nil when any member's
    /// input count is unknown.
    static func counts(for members: [DropRecipeBatchRecord]) -> DropRecipeBatchReceipt.Counts {
        let unknownInputs = members.filter { $0.inputCount == nil }.count
        let terminal = orderingProven(members) ? members.last : nil
        return DropRecipeBatchReceipt.Counts(
            completed: members.reduce(0) { $0 + $1.succeededCount },
            failed: members.reduce(0) { $0 + $1.failedCount },
            skipped: members.reduce(0) { $0 + $1.skippedCount },
            cancelled: members.reduce(0) { $0 + $1.cancelledCount },
            notRun: members.reduce(0) { $0 + $1.notAttemptedCount },
            unconfirmed: members.reduce(0) { $0 + $1.unconfirmedCount },
            recordedReports: members.reduce(0) { $0 + $1.reports.count },
            summarizedSkips: members.reduce(0) { $0 + $1.summarizedSkipCount },
            unrecordedReports: members.reduce(0) { $0 + $1.unknownReportCount },
            unapprovedReady: terminal?.unapprovedReadyCount,
            inputCount: unknownInputs == 0 ? members.compactMap(\.inputCount).reduce(0, +) : nil
        )
    }

    func content(format: DropRecipeReceiptFormat) -> String {
        format == .csv ? csv() : text()
    }

    /// "none" for proven-empty, "unknown" when coverage can't be assessed,
    /// otherwise the comma-separated proven-missing positions.
    private static func missingPartsText(_ missing: [Int]?) -> String {
        guard let missing else { return "unknown" }
        return missing.isEmpty ? "none" : missing.map(String.init).joined(separator: ",")
    }

    private func text() -> String {
        var lines = [
            "droppy_job_receipt=1",
            "record_source=\(recordSource)",
            "job_root_batch_id=\(jobID.uuidString)",
            "job_status=\(status)",
            "job_parts=\(partCount)",
            "job_coverage_proven=\(coverageProven)",
            "job_missing_parts=\(Self.missingPartsText(missingPartIndices))",
            "finished_at=\(DropRecipeBatchReceipt.timestamp(finishedAt))",
            "recipe_id=\(recipeID.uuidString)",
            "recipe_name=\(DropRecipeBatchReceipt.safeText(recipeName))",
            "verification_scope=\(checkedFiles ? "explicit_user_check" : "none")",
        ]
        if let checkedAt {
            lines.append("files_checked_at=\(DropRecipeBatchReceipt.timestamp(checkedAt))")
        }
        lines += [
            "inputs=\(counts.inputCount.map(String.init) ?? "unknown")",
            "completed=\(counts.completed)",
            "failed=\(counts.failed)",
            "skipped=\(counts.skipped)",
            "cancelled=\(counts.cancelled)",
            "not_run=\(counts.notRun)",
            "unconfirmed=\(counts.unconfirmed)",
            "recorded_reports=\(counts.recordedReports)",
            "summarized_skips=\(counts.summarizedSkips)",
            "unrecorded_reports=\(counts.unrecordedReports)",
            "unapproved_ready=\(counts.unapprovedReady.map(String.init) ?? "unknown")",
        ]
        for warning in warnings {
            lines.append("warning_\(warning.key)=\(DropRecipeBatchReceipt.safeText(warning.message))")
        }
        lines.append("parts_begin")
        for part in parts {
            lines.append("part_\(part.index)_begin")
            lines.append("part_index=\(part.index)")
            lines += part.receipt.metadataTextLines()
            lines.append("part_\(part.index)_rows_begin")
            for row in part.rows {
                lines.append([
                    "\(row.key).\(row.kind.rawValue)",
                    "outcome=\(row.outcome.rawValue)",
                    "source=\(DropRecipeBatchReceipt.safeText(row.source))",
                    "output=\(DropRecipeBatchReceipt.safeText(row.output))",
                    "detail=\(DropRecipeBatchReceipt.safeText(row.detail))",
                    "renamed=\(row.renamed)",
                    "count=\(row.count)",
                    "verification=\(row.verification.rawValue)",
                ].joined(separator: " "))
            }
            lines.append("part_\(part.index)_rows_end")
            lines.append("part_\(part.index)_end")
        }
        lines.append("parts_end")
        return lines.joined(separator: "\n") + "\n"
    }

    private func csv() -> String {
        var lines = ["record_type,key,value,source,output,outcome,detail,renamed,count,verification"]
        func append(_ fields: [String]) {
            lines.append(fields.map(DropRecipeBatchReceipt.csvField).joined(separator: ","))
        }
        append(["job", "job_root_batch_id", jobID.uuidString, "", "", "", "", "", "", ""])
        append(["job", "record_source", recordSource, "", "", "", "", "", "", ""])
        append(["job", "job_status", status, "", "", "", "", "", "", ""])
        append(["job", "job_parts", String(partCount), "", "", "", "", "", "", ""])
        append(["job", "coverage_proven", coverageProven ? "true" : "false", "", "", "", "", "", "", ""])
        append(["job", "missing_parts", Self.missingPartsText(missingPartIndices), "", "", "", "", "", "", ""])
        append(["job", "finished_at", DropRecipeBatchReceipt.timestamp(finishedAt), "", "", "", "", "", "", ""])
        append(["job", "recipe_name", recipeName, "", "", "", "", "", "", ""])
        append(["job", "verification_scope", checkedFiles ? "explicit_user_check" : "none", "", "", "", "", "", "", ""])
        if let checkedAt {
            append(["job", "files_checked_at", DropRecipeBatchReceipt.timestamp(checkedAt), "", "", "", "", "", "", ""])
        }
        append(["count", "inputs", counts.inputCount.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        append(["count", "completed", String(counts.completed), "", "", "", "", "", "", ""])
        append(["count", "failed", String(counts.failed), "", "", "", "", "", "", ""])
        append(["count", "skipped", String(counts.skipped), "", "", "", "", "", "", ""])
        append(["count", "cancelled", String(counts.cancelled), "", "", "", "", "", "", ""])
        append(["count", "not_run", String(counts.notRun), "", "", "", "", "", "", ""])
        append(["count", "unconfirmed", String(counts.unconfirmed), "", "", "", "", "", "", ""])
        append(["count", "recorded_reports", String(counts.recordedReports), "", "", "", "", "", "", ""])
        append(["count", "summarized_skips", String(counts.summarizedSkips), "", "", "", "", "", "", ""])
        append(["count", "unrecorded_reports", String(counts.unrecordedReports), "", "", "", "", "", "", ""])
        append(["count", "unapproved_ready", counts.unapprovedReady.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        for warning in warnings {
            append(["warning", warning.key, warning.message, "", "", "", "", "", "", ""])
        }
        for part in parts {
            let prefix = "p\(part.index)."
            append(["part", "\(prefix)index", String(part.index), "", "", "", "", "", "", ""])
            appendPartMetadata(part, prefix: prefix, append: append)
            for row in part.rows {
                append([
                    row.kind.rawValue,
                    row.key,
                    "",
                    row.source,
                    row.output,
                    row.outcome.rawValue,
                    row.detail,
                    row.renamed ? "true" : "false",
                    String(row.count),
                    row.verification.rawValue,
                ])
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Emits one part's field records with `p<n>.` key prefixes. Built from the
    /// same values as `metadataCSVLines` so both formats stay in lockstep.
    private func appendPartMetadata(
        _ part: Part,
        prefix: String,
        append: ([String]) -> Void
    ) {
        let receipt = part.receipt
        append(["part", "\(prefix)batch_id", receipt.batchID.uuidString, "", "", "", "", "", "", ""])
        append(["part", "\(prefix)finished_at", DropRecipeBatchReceipt.timestamp(receipt.finishedAt), "", "", "", "", "", "", ""])
        append(["part", "\(prefix)status", receipt.status, "", "", "", "", "", "", ""])
        append(["part", "\(prefix)recipe_name", receipt.recipeName, "", "", "", "", "", "", ""])
        append(["count", "\(prefix)inputs", receipt.counts.inputCount.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        append(["count", "\(prefix)completed", String(receipt.counts.completed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)failed", String(receipt.counts.failed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)skipped", String(receipt.counts.skipped), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)cancelled", String(receipt.counts.cancelled), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)not_run", String(receipt.counts.notRun), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unconfirmed", String(receipt.counts.unconfirmed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)recorded_reports", String(receipt.counts.recordedReports), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)summarized_skips", String(receipt.counts.summarizedSkips), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unrecorded_reports", String(receipt.counts.unrecordedReports), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unapproved_ready", receipt.counts.unapprovedReady.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        for warning in receipt.warnings {
            append(["part_warning", "\(prefix)\(warning.key)", warning.message, "", "", "", "", "", "", ""])
        }
    }
}

/// A deliberately opened "job results" scope inside Find in Recent. Membership
/// uses the same proven root/continuation `jobID` linkage as the job receipt —
/// never inferred from recipe names, dates, or filenames — and the resolved
/// member records are pinned at open time. Any later archive change that
/// alters the job (root or member removed, record rewritten) makes `resolve`
/// fail so the caller clears the scoped selection instead of silently
/// re-scoping or falling back to another job.
struct DropRecipeJobResultsScope: Equatable, Sendable {
    /// Root batch id — the job's identity anchor.
    let rootID: UUID
    /// Canonical root-first member records resolved when the scope opened.
    let members: [DropRecipeBatchRecord]

    /// Opens a scope for `batch`'s job, or nil when no provable job exists.
    static func open(for batch: DropRecipeBatchRecord,
                     in batches: [DropRecipeBatchRecord]) -> Self? {
        guard let members = DropRecipeJobReceipt.members(for: batch, in: batches),
              let root = members.first else { return nil }
        return Self(rootID: root.id, members: members)
    }

    /// Re-resolves against the current archive. Returns nil when the root
    /// vanished, membership changed, or any member record changed.
    func resolve(in batches: [DropRecipeBatchRecord]) -> Self? {
        guard let root = batches.first(where: { $0.id == rootID }), root.jobID == nil,
              let current = DropRecipeJobReceipt.members(for: root, in: batches),
              current == members else { return nil }
        return self
    }

    /// Approved positions (2,3,…) provably absent from retained history;
    /// nil when coverage can't be assessed at all.
    var missingPartIndices: [Int]? {
        DropRecipeJobReceipt.missingPartIndices(members)
    }

    /// Whether retained records provably cover the whole approved job.
    var coverageProven: Bool {
        DropRecipeJobReceipt.coverageProven(members)
    }

    /// Approved position + total for display labels. The root is implicitly
    /// part 1; continuations use their persisted `jobPartIndex` when present.
    /// `total` is only non-nil when coverage is proven — otherwise claiming a
    /// total would guess at parts the archive can't account for. Returns nil
    /// for records outside this scope.
    func partLabel(for member: DropRecipeBatchRecord) -> (index: Int, total: Int?)? {
        guard let position = members.firstIndex(where: { $0.id == member.id }) else { return nil }
        let approved = member.jobPartIndex ?? (member.jobID == nil ? 1 : nil)
        if let approved {
            let total = coverageProven ? members.dropFirst().compactMap(\.jobPartIndex).max() : nil
            return (approved, total)
        }
        return (position + 1, nil)
    }

    /// Aggregate counts identical to the job receipt's.
    var counts: DropRecipeBatchReceipt.Counts {
        DropRecipeJobReceipt.counts(for: members)
    }

    /// "complete"/"incomplete" under the same rule as the job receipt.
    var isComplete: Bool {
        DropRecipeJobReceipt.isComplete(members)
    }
}

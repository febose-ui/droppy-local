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

    func content(format: DropRecipeReceiptFormat) -> String {
        format == .csv ? csv() : text()
    }

}

/// A deliberately opened "job results" scope inside Find in Recent. Membership
/// uses the same proven root/continuation `jobID` linkage as the job receipt —
/// never inferred from recipe names, dates, or filenames — and the resolved
/// member records are pinned at open time. Any later archive change that
/// alters the job (root or member removed, record rewritten) makes `resolve`
/// fail so the caller clears the scoped selection instead of silently
/// re-scoping or falling back to another job.

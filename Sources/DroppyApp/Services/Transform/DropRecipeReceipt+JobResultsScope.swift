import AppKit
import Foundation

/// Combined receipt over the archived parts of one user-approved multipart
/// job. Membership comes only from persisted `jobID` provenance written by the
/// durable draft/transfer part handoff — never inferred from recipe names,
/// dates, or filenames — so unrelated same-recipe batches and jobs approved
/// Which batches a job-results view covers, and how members resolve inside it.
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

import Foundation

extension DropRecipeJobReceipt {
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
                ($0.jobPartIndex ?? 0, $0.id.uuidString) < ($1.jobPartIndex ?? 0, $1.id.uuidString)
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

    /// Upper bound on assessable part indices so a corrupted archive entry
    /// (e.g. `jobPartIndex = 2_000_000_000`) reports unknown coverage instead of
    /// allocating an unbounded `2...maxIndex` set.
    static let maxAssessablePartIndex = 10_000

    private static func coverage(of members: [DropRecipeBatchRecord]) -> Coverage {
        let continuations = Array(members.dropFirst())
        let indices = continuations.compactMap(\.jobPartIndex)
        guard !continuations.isEmpty,
              indices.count == continuations.count,
              Set(indices).count == indices.count,
              let maxIndex = indices.max(), maxIndex >= 2, maxIndex <= maxAssessablePartIndex,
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
        let minSecond = Double(Int64.min / 2)
        let maxSecond = Double(Int64.max / 2)
        return continuations.allSatisfy { record in
            let secs = record.finishedAt.timeIntervalSince1970
            guard secs.isFinite, secs >= minSecond, secs <= maxSecond else { return false }
            return seenSeconds.insert(Int64(secs)).inserted
        }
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
}

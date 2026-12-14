import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    func retryFinishedAction(for summary: DropRecipeSummary) -> (() -> Void)? {
        guard summary.failedCount > 0, pendingPart == nil else { return nil }
        return { [weak self] in
            guard let self, self.phase.finishedSummary?.id == summary.id,
                  let record = DropRecipeBatchRecord(summary: summary) else { return }
            self.prepareRetryFailed(for: record)
        }
    }

    /// Revalidates live `FileIdentity` for every succeeded output in the active
    /// finished summary before revealing. Never passes missing or replaced
    /// same-path impostors to Finder.
    @discardableResult
    func revealSucceededOutputs(reviewing id: UUID? = nil) -> DropRecipeHistoryVerification.OutputRevealCheck? {
        guard case .finished(let summary) = phase, id == nil || summary.id == id else { return nil }
        return revealVerifiedOutputs(for: summary.reports)
    }

    /// Revalidates live `FileIdentity` for every succeeded output in a Recent
    /// Batch before revealing. Never passes missing or replaced outputs.
    @discardableResult
    func revealBatchOutputs(_ batch: DropRecipeBatchRecord) -> DropRecipeHistoryVerification.OutputRevealCheck {
        revealVerifiedOutputs(for: batch.reports)
    }

    /// Revalidates exactly one recorded successful output selected from a
    /// search result or batch row. A retained filename is only a clue; missing,
    /// replaced, unverifiable, unconfirmed, and non-output rows never reach Finder.
    @discardableResult
    func revealOutput(in batch: DropRecipeBatchRecord, reportID: UUID) -> DropRecipeHistoryVerification.FileStatus? {
        guard let report = batch.reports.first(where: { $0.id == reportID }),
              case .succeeded(let url, _, _) = report.status else { return nil }
        let status = DropRecipeHistoryVerification.verifyFile(url: url, expectedIdentity: report.outputIdentity)
        switch status {
        case .verified(let verifiedURL):
            revealOutputs([verifiedURL])
            actionNotice = nil
        case .missing:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs are no longer on disk."))
        case .replaced:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs were replaced by different files and won’t be revealed."))
        case .unverifiable:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs couldn’t be verified as the original files and won’t be revealed."))
        }
        return status
    }

    func revealVerifiedOutputs(for reports: [DropRecipeItemReport]) -> DropRecipeHistoryVerification.OutputRevealCheck {
        let check = DropRecipeHistoryVerification.checkOutputs(for: reports)
        if !check.verifiedURLs.isEmpty {
            revealOutputs(check.verifiedURLs)
            if check.unverifiedCount > 0 {
                actionNotice = ActionNotice(
                    kind: .warning,
                    message: L10n.f("Revealed %lld verified outputs. %lld missing or replaced outputs were skipped.",
                                    check.verifiedURLs.count, check.unverifiedCount)
                )
            } else {
                actionNotice = nil
            }
        } else if check.totalSucceeded > 0 {
            let message: String
            if check.replacedCount > 0 && check.missingCount == 0 {
                message = L10n.s("Saved outputs were replaced by different files and won’t be revealed.")
            } else if check.missingCount > 0 && check.replacedCount == 0 {
                message = L10n.s("Saved outputs are no longer on disk.")
            } else {
                message = L10n.s("Saved outputs couldn’t be verified as the original files and won’t be revealed.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
        }
        return check
    }

    func deleteHistoryBatch(id: UUID) async {
        await historyStore.remove(id: id)
    }

    /// A Recent-card removal awaiting explicit confirmation. Captures the
    /// exact archive generation at tap time so a moved archive can refuse the
    /// confirmed delete without touching anything.
    struct PendingHistoryRemoval: Equatable, Sendable {
        let batchID: UUID
        let archiveRevision: Int
        let impact: DropRecipeJobReceipt.RemovalImpact
        /// The entry is a lone root whose proven saved remainder uses this
        /// card as its Recent shortcut — the draft itself is never touched.
        let remainderShortcut: Bool
    }

    /// The Recent card's remove action. Standalone entries delete immediately
    /// exactly as before; entries of a proven multipart job — and lone roots
    /// whose saved remainder is proven — wait for explicit confirmation.
    /// Returns true only when the entry was already removed.
    @discardableResult
    func requestHistoryRemoval(for batch: DropRecipeBatchRecord) async -> Bool {
        let impact = DropRecipeJobReceipt.removalImpact(for: batch, in: historyStore.batches)
        guard impact.members != nil else {
            if recentRemainderHandoff(for: batch, in: historyStore.batches) != nil {
                pendingHistoryRemoval = PendingHistoryRemoval(
                    batchID: batch.id, archiveRevision: historyStore.archiveRevision,
                    impact: impact, remainderShortcut: true)
                return false
            }
            await deleteHistoryBatch(id: batch.id)
            return true
        }
        pendingHistoryRemoval = PendingHistoryRemoval(
            batchID: batch.id, archiveRevision: historyStore.archiveRevision,
            impact: impact, remainderShortcut: false)
        return false
    }

    func cancelHistoryRemoval() {
        pendingHistoryRemoval = nil
    }

    /// Confirms the pending removal: revalidates the exact archive generation
    /// and entry captured when the dialog opened. A stale or moved archive
    /// refuses honestly — nothing is touched, including unrelated entries.
    @discardableResult
    func confirmHistoryRemoval() async -> Bool {
        guard let pending = pendingHistoryRemoval else { return false }
        pendingHistoryRemoval = nil
        guard historyStore.archiveRevision == pending.archiveRevision,
              historyStore.batches.contains(where: { $0.id == pending.batchID }) else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s(
                "History changed since the confirmation. Nothing was removed — try again."))
            return false
        }
        await historyStore.remove(id: pending.batchID)
        return true
    }

    /// Plain-language explanation for the removal confirmation: what is
    /// forgotten, what remains, and that files and saved remainders stay.
    static func historyRemovalMessage(for pending: PendingHistoryRemoval) -> String {
        if pending.remainderShortcut {
            return L10n.s("This batch has a saved remainder waiting for review. Removing only this entry loses its Recent shortcut — the saved draft itself is not deleted or changed. Source files and exported outputs are not deleted.")
        }
        guard let members = pending.impact.members else { return "" }
        if pending.impact.isRoot {
            return L10n.f("This entry anchors a multi-part job. Removing only it leaves %lld other part(s) in Recent as individual entries — the combined job view and job receipt will no longer include them. Source files, exported outputs, and saved remainders are not deleted.",
                          members.count - 1)
        }
        if let partIndex = pending.impact.partIndex {
            return L10n.f("This entry is approved part %lld of a multi-part job. Removing only it leaves the other parts in Recent; the job receipt will show the gap instead of this part. Source files, exported outputs, and saved remainders are not deleted.",
                          partIndex)
        }
        return L10n.s("This entry is part of a multi-part job. Removing only it leaves the other parts in Recent; the job receipt will show the gap instead of this part. Source files, exported outputs, and saved remainders are not deleted.")
    }

    func clearAllHistory() async {
        await historyStore.clearAll()
    }


}

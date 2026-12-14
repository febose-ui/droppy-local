import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeRecentSearchView {
    func emptyState(_ message: String, legacyNote: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.s("Search stays in memory. Files are checked only when you choose Reveal, retry, remaining files, or Check files now."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if legacyNote {
                    Text(L10n.s("Some older records are incomplete. Files they omitted cannot be found or recovered here."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    /// The deliberate job-results scope header: aggregate counts, explicit
    /// part boundaries, and the honest limits of the linkage. Pure archive
    /// data only — opening or typing here never touches the filesystem.
    func jobScopeHeader(_ scope: DropRecipeJobResultsScope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "square.on.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(L10n.s("Job results"))
                    .font(DroppyUI.bodyFont(.semibold))
                TagPill(text: scope.isComplete ? L10n.s("Complete") : L10n.s("Incomplete"),
                        tint: scope.isComplete ? accentColor : warningColor)
                Spacer(minLength: 4)
                Button(L10n.s("Show all batches")) { exitJobScope() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Text(jobScopeSummary(scope))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 31)
            ForEach(scope.members, id: \.id) { member in
                HStack(spacing: 6) {
                    if let label = scope.partLabel(for: member) {
                        if let total = label.total {
                            Text(L10n.f("Part %lld of %lld", label.index, total))
                                .font(DroppyUI.bodyFont(.semibold))
                        } else {
                            Text(L10n.f("Part %lld", label.index))
                                .font(DroppyUI.bodyFont(.semibold))
                        }
                    }
                    if member.isInterrupted {
                        TagPill(text: L10n.s("Interrupted"), tint: warningColor)
                    }
                    Spacer(minLength: 4)
                    Text(groupContext(member))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.leading, 31)
            }
            if let missing = scope.missingPartIndices {
                ForEach(missing, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text(L10n.f("Part %lld", index))
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(Color.secondary)
                        TagPill(text: L10n.s("Missing"), tint: warningColor)
                        Spacer(minLength: 4)
                    }
                }
            }
            if !scope.coverageProven {
                Text(L10n.s("This job's approved parts aren't all accounted for in history."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.s("Only batches proven to belong to this job are shown. Older records without job links remain separate."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// The scoped saved-remainder handoff: only a durable draft or explicitly
    /// recoverable transfer whose persisted jobID proves membership in THIS
    /// job is offered. Everything else reports why honestly — still checking,
    /// none saved, unproven, or another job — and staging still goes through
    /// the existing draft/transfer preview, which requires a separate
    /// explicit confirm before anything runs.
    func jobScopeRemainder(_ scope: DropRecipeJobResultsScope) -> some View {
        let handoff = session.jobRemainderHandoff(rootID: scope.rootID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(L10n.s("Saved remainder"))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            if handoff.records.isEmpty {
                Text(jobRemainderUnavailableText(handoff.unavailable))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(handoff.records.enumerated()), id: \.offset) { _, record in
                    jobRemainderRecord(record)
                }
                if !handoff.records.contains(where: { jobRemainderCanOpen($0) }) {
                    Text(L10n.s("Finish or clear the open preview or running job before reviewing the saved remainder."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    func jobRemainderRecord(_ record: DropRecipeSession.JobRemainderRecord) -> some View {
        var alreadyStaged = false
        var overlapsDraft = false
        switch record {
        case .draft(let draft):
            alreadyStaged = session.stagedBatch?.origin.draft == draft
        case .transfer(let transfer, let overlaps):
            alreadyStaged = session.stagedBatch?.origin.transfer == transfer
            overlapsDraft = overlaps
        }
        return VStack(alignment: .leading, spacing: 4) {
            if let recipe = record.recipe {
                Text(L10n.f("Pending files: %lld · %@", record.pendingCount, recipe.name))
                    .font(DroppyUI.bodyFont(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let path = recipe.destinationPath {
                    Label(path, systemImage: "folder")
                        .font(DroppyUI.bodyFont())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            if overlapsDraft {
                Text(L10n.s("The same files are also still in the saved draft."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if alreadyStaged {
                Text(L10n.s("This remainder is already staged for review."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button(L10n.s("Review saved remainder")) { reviewJobRemainder(record) }
                        .buttonStyle(.borderedProminent)
                        .tint(accentColor)
                        .controlSize(.small)
                        .disabled(!jobRemainderCanOpen(record))
                    Text(L10n.s("Reviewing checks the originals and destination. Nothing runs until you confirm."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    func jobRemainderCanOpen(_ record: DropRecipeSession.JobRemainderRecord) -> Bool {
        switch record {
        case .draft: return session.canOpenDraft
        case .transfer: return session.canOpenTransfer
        }
    }

    func reviewJobRemainder(_ record: DropRecipeSession.JobRemainderRecord) {
        switch record {
        case .draft(let draft): Task { await session.openDraft(draft) }
        case .transfer(let transfer, _): Task { await session.openTransfer(transfer) }
        }
    }

    func jobRemainderUnavailableText(
        _ unavailable: DropRecipeSession.JobRemainderHandoff.Unavailable?
    ) -> String {
        guard let unavailable else { return L10n.s("This job has no saved remainder.") }
        switch unavailable {
        case .checking:
            return L10n.s("Checking the saved remainder…")
        case .unproven:
            return L10n.s("The saved remainder can't be proven to belong to this job.")
        case .otherJob:
            return L10n.s("The saved remainder belongs to a different job.")
        case .none:
            return L10n.s("This job has no saved remainder.")
        }
    }

    /// Aggregate job counts for the scope header — the same numbers the job
    /// receipt reports, including the honest unknown/left-unapproved states.
    func jobScopeSummary(_ scope: DropRecipeJobResultsScope) -> String {
        let counts = scope.counts
        var summary = L10n.f("%lld saved · %lld failed · %lld skipped",
                             counts.completed, counts.failed, counts.skipped)
        if counts.cancelled > 0 { summary += L10n.f(" · %lld cancelled", counts.cancelled) }
        if counts.notRun > 0 { summary += L10n.f(" · %lld not run", counts.notRun) }
        if counts.unconfirmed > 0 { summary += L10n.f(" · %lld unconfirmed", counts.unconfirmed) }
        if let unapproved = counts.unapprovedReady, unapproved > 0 {
            summary += L10n.f(" · %lld left unapproved", unapproved)
        }
        return summary
    }

    func rowReceiptRequest(batch: DropRecipeBatchRecord,
                                   report: DropRecipeItemReport) -> DropRecipeReceiptRequest {
        let focus = DropRecipeReceiptRowFocus(batchID: batch.id, reportID: report.id)
        let members: [DropRecipeBatchRecord]?
        if let jobScope, jobScope.members.contains(where: { $0.id == batch.id }) {
            members = jobScope.members
        } else {
            members = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches)
        }
        if let members, let root = members.first {
            return .job(root: root, members: Array(members.dropFirst()),
                        revision: historyStore.archiveRevision, focusing: focus)
        }
        return .archive(batch, revision: historyStore.archiveRevision, focusing: report.id)
    }


}

import AppKit
import CryptoKit
import SwiftUI

extension DropRecipesQuickView {
    @ViewBuilder
    var recentContent: some View {
        if let warning = historyStore.loadWarning {
            warningBanner(warning)
        }

        DropRecipeRecentSearchView(session: session, historyStore: historyStore, compact: true,
                                   initiallyOpen: initialSearchOpen, initialQuery: initialSearchQuery,
                                   initialSelectedOutputs: initialSelectedOutputs,
                                   initialBasketFeedback: initialBasketFeedback,
                                   jobScopeRequest: $jobScopeRequest,
                                   basketReviewRequest: $basketReviewRequest) {
            selectedTab = .run
        }

        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(L10n.s("Recent batches"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(Color.primary)
                    if !visibleRecentBatches.isEmpty {
                        TagPill(text: String(visibleRecentBatches.count), tint: DropRecipeWorkflowUI.accent)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text(L10n.s("Clearing history never deletes exported files."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if session.phase.isRunning {
                    Text(L10n.s("Clearing Recent keeps recovery for the active batch."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if !visibleRecentBatches.isEmpty || historyStore.loadWarning != nil {
                Button(L10n.s("Clear All")) {
                    Task {
                        await session.clearAllHistory()
                        if historyStore.batches.isEmpty {
                            liveSnapshots = [:]
                            expandedBatchID = nil
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(historyStore.isEditing)
                .help(L10n.s("Clearing history never deletes exported files."))
            }
        }

        if !historyStore.isLoaded {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.s("Loading recent batches…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if historyStore.isEditing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.s("Updating recent batches…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            .accessibilityElement(children: .combine)
        }

        if historyStore.isLoaded && visibleRecentBatches.isEmpty && historyStore.loadWarning == nil {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DroppyUI.mint)
                            .frame(width: 28, height: 28)
                            .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        Text(L10n.s("No recent batches yet"))
                            .font(DroppyUI.emphasisFont(.semibold))
                    }
                    Text(L10n.s("Completed, cancelled, and interrupted runs appear here and stay available after Droppy relaunches."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.s("Run")) { selectedTab = .run }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .controlSize(.small)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if !visibleRecentBatches.isEmpty {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(visibleRecentBatches) { batch in
                    recentBatchCard(batch)
                }
            }
        }
    }

    func recentBatchCard(_ batch: DropRecipeBatchRecord) -> some View {
        let isExpanded = expandedBatchID == batch.id
        let jobMembers = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches)
        return DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        expandedBatchID = isExpanded ? nil : batch.id
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: batchStatusSymbol(batch))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(batchStatusTint(batch))
                                .frame(width: 28, height: 28)
                                .background(batchStatusTint(batch).opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(batch.recipe.name)
                                        .font(DroppyUI.emphasisFont(.semibold))
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(batch.recipe.name)
                                    TagPill(text: batchStatusLabel(batch), tint: batchStatusTint(batch))
                                    if let part = batchPartLabel(batch) {
                                        TagPill(text: part, tint: DropRecipeWorkflowUI.accent)
                                    }
                                }
                                Text(batchCountsText(batch))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                    .monospacedDigit()
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(batch.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                Text(batch.recipe.shortSummary)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(batch.recipe.shortSummary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .padding(.top, 3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.f("Toggle batch details for %@", batch.recipe.name))
                    .accessibilityValue(batch.isInterrupted
                        ? L10n.f("%@ · %@", L10n.s("Interrupted"), batchCountsText(batch))
                        : batchCountsText(batch))

                    Button {
                        Task {
                            if await session.requestHistoryRemoval(for: batch) {
                                if expandedBatchID == batch.id { expandedBatchID = nil }
                                liveSnapshots.removeValue(forKey: batch.id)
                            }
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.s("Remove from history"))
                    .accessibilityLabel(L10n.f("Remove %@ batch from history", batch.recipe.name))
                    .disabled(historyStore.isEditing)
                }
                .padding(12)

                VStack(alignment: .leading, spacing: 4) {
                    if batch.unknownReportCount > 0 || batch.mayBeLegacyTruncated {
                        Text(batch.unknownReportCount > 0
                             ? L10n.f("Only %lld of %lld files are recorded. Unrecorded files are not available for recovery.",
                                      batch.reports.count, batch.inputCount ?? batch.reports.count)
                             : L10n.f("This older record may be incomplete. History previously kept at most %lld files.",
                                      DropRecipeHistoryStore.maxReportsPerBatch))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if batch.summarizedSkipCount > 0 {
                        Text(L10n.f("Individual reports: %lld · Skips summarized: %lld", batch.reports.count, batch.summarizedSkipCount))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let count = batch.unapprovedReadyCount, count > 0 {
                        Text(L10n.f("At approval, %lld other ready files were staged outside this part. Check Run for a saved draft.", count))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, isExpanded ? 0 : 10)

                if isExpanded {
                    Divider().opacity(0.25)

                    VStack(alignment: .leading, spacing: 8) {
                        if batch.reports.isEmpty {
                            Text(L10n.s("No files can be reviewed."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                        } else {
                            Group {
                                if batch.reports.count > 6 {
                                    ScrollView(.vertical) {
                                        DropRecipeReportList(reports: batch.reports, liveSnapshot: liveSnapshots[batch.id])
                                    }
                                    .frame(maxHeight: 150)
                                } else {
                                    DropRecipeReportList(reports: batch.reports, liveSnapshot: liveSnapshots[batch.id])
                                }
                            }
                        }

                        if let skips = batch.summarizedSkips {
                            ForEach(DropRecipeSkipReason.allCases, id: \.self) { reason in
                                if let count = skips[reason] {
                                    Text(L10n.f("%lld skipped: %@", count, reason.message))
                                        .font(DroppyUI.bodyFont())
                                        .foregroundStyle(Color.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        if batch.isInterrupted {
                            Text(batch.unconfirmedCount > 0
                                 ? L10n.s("This batch stopped before finishing. Unconfirmed files stopped mid-file and are never run or marked saved automatically.")
                                 : L10n.s("This batch stopped before finishing. Nothing resumes automatically; preview the remaining files when ready."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)

                    Divider().opacity(0.25)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 8)], alignment: .leading, spacing: 8) {
                        if batch.reports.contains(where: { report in
                            guard report.outputIdentity != nil,
                                  case .succeeded = report.status else { return false }
                            return true
                        }) {
                            Button(L10n.s("Review outputs for Basket")) {
                                basketReviewRequest = batch.id
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .keyboardShortcut("b", modifiers: .command)
                            .help(L10n.s("Opens the explicit Basket review. Nothing is copied until you confirm."))
                            .accessibilityLabel(L10n.s("Review outputs for Basket"))
                            .accessibilityHint(L10n.s("Opens the explicit Basket review. Nothing is copied until you confirm."))
                        }
                        if batch.succeededCount > 0 {
                            Button(L10n.s("Reveal in Finder")) {
                                _ = session.revealBatchOutputs(batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
                        }
                        if batch.isInterrupted && batch.notAttemptedCount > 0 {
                            Button(L10n.s("Preview Remaining")) {
                                let outcome = session.prepareRunRemaining(for: batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                                if case .staged = outcome {
                                    selectedTab = .run
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                        }
                        if batch.failedCount > 0 {
                            Button(L10n.s("Preview Retry Failed")) {
                                let outcome = session.prepareRetryFailed(for: batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                                if case .staged = outcome {
                                    selectedTab = .run
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                        }
                        Button(L10n.s("Receipt…")) {
                            receiptRequest = .archive(batch, revision: historyStore.archiveRevision)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        if let jobMembers {
                            Button(L10n.s("Job receipt…")) {
                                receiptRequest = .job(root: jobMembers[0], members: Array(jobMembers.dropFirst()),
                                                      revision: historyStore.archiveRevision)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            Button(L10n.s("View job results")) {
                                jobScopeRequest = batch.id
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .help(L10n.s("Show only the batches proven to belong to this job"))
                        }
                        if let remainder = session.recentRemainderHandoff(for: batch, in: historyStore.batches),
                           let record = remainder.records.first {
                            Button(L10n.s("Review saved remainder")) {
                                reviewRecentRemainder(record)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .help(L10n.s("Reviewing checks the originals and destination. Nothing runs until you confirm."))
                            .disabled(!recentRemainderCanOpen(record))
                        }
                    }
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func batchStatusLabel(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted { return L10n.s("Interrupted") }
        if batch.wasCancelled { return L10n.s("Cancelled") }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return L10n.s("Failed") }
        if batch.failedCount > 0 { return L10n.s("Needs review") }
        return L10n.s("Completed")
    }

    func batchPartLabel(_ batch: DropRecipeBatchRecord) -> String? {
        guard let members = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches),
              members.count > 1 else { return nil }
        let approved = batch.jobPartIndex ?? (batch.jobID == nil ? 1 : nil)
        let index = approved ?? ((members.firstIndex(where: { $0.id == batch.id }) ?? 0) + 1)
        if DropRecipeJobReceipt.coverageProven(members),
           let total = members.dropFirst().compactMap(\.jobPartIndex).max() {
            return L10n.f("Part %lld of %lld", index, total)
        }
        return L10n.f("Part %lld", index)
    }

    func recentRemainderCanOpen(_ record: DropRecipeSession.JobRemainderRecord) -> Bool {
        switch record {
        case .draft: return session.canOpenDraft
        case .transfer: return session.canOpenTransfer
        }
    }

    /// Same explicit preview path as the job-results remainder section: the
    /// durable record stages a preview only — nothing runs until the user
    /// confirms on the Run tab.
    func reviewRecentRemainder(_ record: DropRecipeSession.JobRemainderRecord) {
        switch record {
        case .draft(let draft):
            Task {
                await session.openDraft(draft)
                if session.stagedBatch?.origin.draft == draft { selectedTab = .run }
            }
        case .transfer(let transfer, _):
            Task {
                await session.openTransfer(transfer)
                if session.stagedBatch?.origin.transfer == transfer { selectedTab = .run }
            }
        }
    }

    func batchStatusSymbol(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted { return "bolt.slash.circle.fill" }
        if batch.wasCancelled { return "stop.circle.fill" }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return "exclamationmark.triangle.fill" }
        if batch.failedCount > 0 { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }

    func batchStatusTint(_ batch: DropRecipeBatchRecord) -> Color {
        if batch.isInterrupted { return DroppyUI.amber }
        if batch.wasCancelled { return DroppyUI.amber }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return .red }
        if batch.failedCount > 0 { return DroppyUI.amber }
        return DroppyUI.mint
    }

    func batchCountsText(_ batch: DropRecipeBatchRecord) -> String {
        var counts = [L10n.f("%lld saved · %lld failed · %lld skipped",
                             batch.succeededCount, batch.failedCount, batch.skippedCount)]
        if batch.cancelledCount > 0 { counts.append(L10n.f("%lld cancelled", batch.cancelledCount)) }
        if batch.notAttemptedCount > 0 { counts.append(L10n.f("%lld not run", batch.notAttemptedCount)) }
        if batch.unconfirmedCount > 0 { counts.append(L10n.f("%lld unconfirmed", batch.unconfirmedCount)) }
        return counts.joined(separator: " · ")
    }


}

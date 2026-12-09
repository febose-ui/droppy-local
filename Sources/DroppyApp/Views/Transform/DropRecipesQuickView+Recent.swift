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

        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Recent batches"))
                    .font(DroppyUI.emphasisFont(.semibold))
                Text(L10n.s("Clearing history never deletes exported files."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                if session.phase.isRunning {
                    Text(L10n.s("Clearing Recent keeps recovery for the active batch."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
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
            }
        }

        if !historyStore.isLoaded {
            ProgressView(L10n.s("Loading recent batches…"))
                .controlSize(.small)
        } else if historyStore.isEditing {
            ProgressView(L10n.s("Updating recent batches…"))
                .controlSize(.small)
        }

        if historyStore.isLoaded && visibleRecentBatches.isEmpty && historyStore.loadWarning == nil {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.s("No recent batches yet"))
                        .font(DroppyUI.emphasisFont(.semibold))
                    Text(L10n.s("Completed, cancelled, and interrupted runs appear here and stay available after Droppy relaunches."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(DroppyUI.Space.l)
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
        return DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        expandedBatchID = isExpanded ? nil : batch.id
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: batchStatusSymbol(batch))
                                .font(DroppyUI.emphasisFont())
                                .foregroundStyle(batchStatusTint(batch))
                                .padding(.top, DroppyUI.Space.xxs)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(batch.recipe.name)
                                        .font(DroppyUI.emphasisFont(.semibold))
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(1)
                                    if batch.isInterrupted {
                                        TagPill(text: L10n.s("Interrupted"), tint: DroppyUI.amber)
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
                            }
                            Spacer(minLength: 4)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(DroppyUI.bodyFont(.semibold))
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
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.s("Remove from history"))
                    .accessibilityLabel(L10n.f("Remove %@ batch from history", batch.recipe.name))
                    .disabled(historyStore.isEditing)
                }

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

                if isExpanded {
                    Divider().opacity(0.25)

                    Text(batch.recipe.shortSummary)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)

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

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        Button(L10n.s("Receipt…")) {
                            receiptRequest = .archive(batch, revision: historyStore.archiveRevision)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        if let jobMembers = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches) {
                            Button(L10n.s("Job receipt…")) {
                                receiptRequest = .job(root: jobMembers[0], members: Array(jobMembers.dropFirst()),
                                                      revision: historyStore.archiveRevision)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button(L10n.s("View job results")) {
                                jobScopeRequest = batch.id
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L10n.s("Show only the batches proven to belong to this job"))
                        }
                        if let remainder = session.recentRemainderHandoff(for: batch, in: historyStore.batches),
                           let record = remainder.records.first {
                            Button(L10n.s("Review saved remainder")) {
                                reviewRecentRemainder(record)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L10n.s("Reviewing checks the originals and destination. Nothing runs until you confirm."))
                            .disabled(!recentRemainderCanOpen(record))
                        }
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
                            .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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

    func persistenceErrorBanner(_ message: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

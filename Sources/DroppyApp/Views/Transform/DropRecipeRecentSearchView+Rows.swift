import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeRecentSearchView {
    func searchGroup(_ group: DropRecipeRecentSearchGroup) -> some View {
        let jobMembers = jobScope == nil
            ? DropRecipeJobReceipt.members(for: group.batch, in: historyStore.batches) : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(group.batch.recipe.name)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let scope = jobScope, let label = scope.partLabel(for: group.batch) {
                            TagPill(
                                text: label.total.map { L10n.f("Part %lld of %lld", label.index, $0) }
                                    ?? L10n.f("Part %lld", label.index),
                                tint: accentColor)
                        }
                        if group.batch.isInterrupted {
                            TagPill(text: L10n.s("Interrupted"), tint: warningColor)
                        }
                    }
                    Text(group.batch.finishedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                    Text(groupContext(group.batch))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Menu {
                    Button(L10n.s("Receipt…")) {
                        receiptRequest = .archive(group.batch, revision: historyStore.archiveRevision)
                    }
                    if let jobMembers {
                        Button(L10n.s("Job receipt…")) {
                            receiptRequest = .job(root: jobMembers[0], members: Array(jobMembers.dropFirst()),
                                                  revision: historyStore.archiveRevision)
                        }
                        Button(L10n.s("View job results")) {
                            applyJobScope(DropRecipeJobResultsScope(rootID: jobMembers[0].id, members: jobMembers))
                        }
                    }
                    if let remainder = session.recentRemainderHandoff(for: group.batch, in: historyStore.batches),
                       let record = remainder.records.first {
                        Button(L10n.s("Review saved remainder")) { reviewJobRemainder(record) }
                            .disabled(!jobRemainderCanOpen(record))
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(DroppyUI.titleFont(.medium))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.s("Batch actions"))
                .help(L10n.s("Batch actions"))
            }
            if group.batch.unknownReportCount > 0 || group.batch.mayBeLegacyTruncated {
                Text(group.batch.unknownReportCount > 0
                     ? L10n.f("Only %lld of %lld files are recorded. Unrecorded files are not available for recovery.",
                              group.batch.reports.count, group.batch.inputCount ?? group.batch.reports.count)
                     : L10n.f("This older record may be incomplete. History previously kept at most %lld files.",
                              DropRecipeHistoryStore.maxReportsPerBatch))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.matches) { match in
                    searchMatchRow(match, batch: group.batch)
                }
            }
        }
        .padding(DroppyUI.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.055), lineWidth: 1)
        )
    }

    func searchMatchRow(_ match: DropRecipeRecentSearchMatch, batch: DropRecipeBatchRecord) -> some View {
        let report = match.report
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if match.outcome == .completed {
                    Button {
                        toggleOutputSelection(batch: batch, report: report)
                    } label: {
                        Image(systemName: selectionContains(batchID: batch.id, reportID: report.id)
                              ? "checkmark.square.fill" : (report.outputIdentity == nil ? "circle.slash" : "square"))
                            .font(DroppyUI.emphasisFont(.semibold))
                            .foregroundStyle(selectionContains(batchID: batch.id, reportID: report.id) ? accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(basketAdditionInProgress || report.outputIdentity == nil)
                    .accessibilityLabel(selectionContains(batchID: batch.id, reportID: report.id)
                                        ? L10n.f("Remove output %@ from Basket selection", basketOutputDisplayName(report))
                                        : L10n.f("Select output %@ for Basket", basketOutputDisplayName(report)))
                    .accessibilityHint(report.outputIdentity == nil
                                       ? L10n.s("This older row has no durable output identity.")
                                       : L10n.s("The file is checked again before entering Basket."))
                    .padding(.top, DroppyUI.Space.xxs)
                }
                Image(systemName: outcomeSymbol(match.outcome))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(outcomeTint(match.outcome))
                    .padding(.top, DroppyUI.Space.xxs)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(report.sourceName)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        TagPill(text: outcomeTitle(match.outcome), tint: outcomeTint(match.outcome),
                                icon: outcomeSymbol(match.outcome))
                        Button(L10n.s("Receipt…")) {
                            receiptRequest = rowReceiptRequest(batch: batch, report: report)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help(L10n.s("Open the receipt with this file row focused"))
                        .accessibilityLabel(L10n.f("Receipt for %@", report.sourceName))
                        .accessibilityHint(L10n.s("Opens the receipt with this file row focused."))
                    }
                    if let outputName = match.outputName {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right")
                                .font(DroppyUI.captionFont(.bold))
                                .foregroundStyle(Color.secondary)
                            Text(outputName)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(match.matchedOutput ? accentColor : Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Text(rowContext(batch: batch, report: report))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rowContext(batch: batch, report: report))
                }
            }

            switch match.outcome {
            case .completed:
                HStack(spacing: 8) {
                    Button(L10n.s("Reveal")) {
                        _ = session.revealOutput(in: batch, reportID: report.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .controlSize(.small)
                    .disabled(historyStore.isEditing)
                    Text(L10n.s("Revalidated before opening"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.leading, compact ? 22 : 28)
            case .failed:
                Button(L10n.s("Preview Retry")) {
                    let outcome = session.prepareRetryFailed(for: batch, reportID: report.id)
                    if case .staged = outcome {
                        close()
                        onStaged()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                .padding(.leading, compact ? 22 : 28)
            case .pending:
                Button(L10n.s("Preview Remaining")) {
                    let outcome = session.prepareRunRemaining(for: batch, reportID: report.id)
                    if case .staged = outcome {
                        close()
                        onStaged()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                .padding(.leading, compact ? 22 : 28)
            case .unconfirmed:
                Text(L10n.s("Stopped before a durable receipt. Kept separate; never revealed or retried as saved."))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(warningColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, compact ? 22 : 28)
            case .skipped, .cancelled:
                EmptyView()
            }
        }
        .padding(DroppyUI.Space.sm)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }

    func rowContext(batch: DropRecipeBatchRecord, report: DropRecipeItemReport) -> String {
        var pieces: [String] = []
        if let part = partContext(for: batch) {
            pieces.append(part)
        } else {
            pieces.append(batch.finishedAt.formatted(date: .omitted, time: .shortened))
        }
        let sourceParent = report.sourceURL.deletingLastPathComponent().lastPathComponent
        if !sourceParent.isEmpty { pieces.append(sourceParent) }
        if case .succeeded(let outputURL, _, _) = report.status {
            let outputParent = outputURL.deletingLastPathComponent().lastPathComponent
            if !outputParent.isEmpty { pieces.append("→ \(outputParent)") }
        }
        return pieces.joined(separator: " · ")
    }

    func partContext(for batch: DropRecipeBatchRecord) -> String? {
        if let scope = jobScope, let label = scope.partLabel(for: batch) {
            if let total = label.total { return L10n.f("Part %lld of %lld", label.index, total) }
            return L10n.f("Part %lld", label.index)
        }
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

}

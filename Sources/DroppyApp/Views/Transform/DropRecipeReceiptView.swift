import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropRecipeReceiptPreviewView: View {
    @ObservedObject var historyStore: DropRecipeHistoryStore
    @ObservedObject private var l10n = L10n.shared
    let request: DropRecipeReceiptRequest
    @Environment(\.dismiss) private var dismiss

    @State private var format: DropRecipeReceiptFormat = .text
    @State private var liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
    @State private var checkedAt: Date?
    @State private var isChecking = false
    @State private var notice: String?

    private var isCurrent: Bool {
        request.isCurrent(in: historyStore)
    }

    private var isJob: Bool { request.jobBatches != nil }

    private var receiptContent: String {
        if let members = request.jobBatches {
            return DropRecipeJobReceipt(
                members: members,
                liveSnapshots: liveSnapshots,
                checkedAt: checkedAt,
                recordSource: request.recordSource
            ).content(format: format)
        }
        return DropRecipeBatchReceipt(
            batch: request.batch,
            liveSnapshot: liveSnapshots[request.batch.id],
            checkedAt: checkedAt,
            recordSource: request.recordSource
        ).content(format: format)
    }

    private var formatTitle: String {
        format == .csv ? "CSV" : L10n.s("Plain text")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DroppyUI.mint)
                    .frame(width: 32, height: 32)
                    .background(DroppyUI.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(isJob ? "Job receipt" : "Batch receipt"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(L10n.s("Preview the exact local record before copying or saving it."))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button(L10n.s("Done")) { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            if !isCurrent {
                Text(L10n.s("This Recent record changed. Close and reopen the receipt."))
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            HStack(spacing: 10) {
                Picker(L10n.s("Format"), selection: $format) {
                    Text(L10n.s("Plain text")).tag(DropRecipeReceiptFormat.text)
                    Text("CSV").tag(DropRecipeReceiptFormat.csv)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 190)
                .accessibilityLabel(L10n.s("Receipt format"))

                Spacer(minLength: 8)

                Button(isChecking ? L10n.s("Checking files…") : L10n.s("Check files now")) {
                    checkFiles()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isChecking || !isCurrent)
                .help(L10n.s("Explicitly re-check recorded files without changing them."))
            }

            ScrollView(.vertical) {
                Text(receiptContent)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(DroppyUI.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                Button(L10n.s("Copy receipt")) { copyReceipt() }
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
                    .disabled(!isCurrent)
                Button(L10n.s("Save receipt…")) { saveReceipt() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isCurrent)
                Spacer(minLength: 8)
                if isChecking {
                    ProgressView().controlSize(.small)
                }
            }

            if let notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(minWidth: 460, idealWidth: 560, minHeight: 430, idealHeight: 620)
        .background(SettingsMetrics.background)
        .preferredColorScheme(.dark)
    }

    private func checkFiles() {
        guard !isChecking, isCurrent else { return }
        isChecking = true
        notice = nil
        let batches = request.requiredBatches
        Task {
            var snapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
            for batch in batches {
                let snapshot = await Task.detached(priority: .userInitiated) {
                    DropRecipeHistoryVerification.inspectBatch(batch)
                }.value
                snapshots[batch.id] = snapshot
            }
            liveSnapshots = snapshots
            checkedAt = Date()
            isChecking = false
        }
    }

    private func copyReceipt() {
        guard isCurrent else { return }
        if DropRecipeReceiptIO.copy(receiptContent) {
            notice = L10n.s("Receipt copied")
        } else {
            notice = L10n.s("Receipt export failed")
        }
    }

    private func saveReceipt() {
        guard isCurrent else { return }
        let snapshots = liveSnapshots
        let checked = checkedAt
        let selectedFormat = format
        Task { @MainActor in
            let outcome = await DropRecipeReceiptExporter.save(
                request: request,
                historyStore: historyStore,
                liveSnapshot: snapshots[request.batch.id],
                jobLiveSnapshots: isJob ? snapshots : nil,
                checkedAt: checked,
                format: selectedFormat,
                chooseDestination: { chooseSaveDestination(format: selectedFormat) }
            )
            switch outcome {
            case .written:
                notice = L10n.s("Receipt saved")
            case .cancelled:
                break
            case .stale:
                notice = L10n.s("This Recent record changed. Close and reopen the receipt.")
            case .collision:
                notice = L10n.s("A file already exists at that location. Choose a different name.")
            case .failed:
                notice = L10n.s("Receipt export failed")
            }
        }
    }

    private func chooseSaveDestination(format: DropRecipeReceiptFormat) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = format == .csv ? [.commaSeparatedText] : [.plainText]
        panel.nameFieldStringValue = DropRecipeReceiptIO.fileName(
            batchID: request.batch.id, format: format, job: isJob
        )
        panel.canCreateDirectories = true
        panel.title = L10n.s(isJob ? "Save job receipt" : "Save batch receipt")
        panel.prompt = L10n.s("Save")
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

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

    private var accentColor: Color { Color(nsColor: .systemGreen) }
    private var warningColor: Color { Color(nsColor: .systemOrange) }

    private var effectiveLiveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot]? {
        liveSnapshots.isEmpty ? nil : liveSnapshots
    }

    private var focusedReceipt: DropRecipeReceiptFocusedRow? {
        request.focusedRow(liveSnapshots: effectiveLiveSnapshots)
    }

    private var focusedReceiptRow: DropRecipeBatchReceipt.Row? {
        focusedReceipt?.row
    }

    private func focusedRowText(in content: String) -> String? {
        guard let row = focusedReceiptRow,
              let range = DropRecipeReceiptRowLocator.lineRange(in: content, row: row, format: format) else { return nil }
        return String(content[range])
    }

    private var receiptContent: String {
        if let members = request.jobBatches {
            return DropRecipeJobReceipt(
                members: members,
                liveSnapshots: effectiveLiveSnapshots,
                checkedAt: checkedAt,
                recordSource: request.recordSource
            ).content(format: format)
        }
        return DropRecipeBatchReceipt(
            batch: request.batch,
            liveSnapshot: effectiveLiveSnapshots?[request.batch.id],
            checkedAt: checkedAt,
            recordSource: request.recordSource
        ).content(format: format)
    }

    var body: some View {
        let content = receiptContent
        return VStack(spacing: 0) {
            header
            cardDivider
            VStack(alignment: .leading, spacing: 10) {
                if !isCurrent {
                    Text(L10n.s("This Recent record changed. Close and reopen the receipt."))
                        .font(.system(size: 11))
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(warningColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityLabel(L10n.s("This Recent record changed. Close and reopen the receipt."))
                }

                if let focusedReceipt {
                    selectedFileCard(focusedReceipt, rowText: focusedRowText(in: content))
                }

                HStack(spacing: 8) {
                    Picker(L10n.s("Format"), selection: $format) {
                        Text(L10n.s("Plain text")).tag(DropRecipeReceiptFormat.text)
                        Text("CSV").tag(DropRecipeReceiptFormat.csv)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                    .accessibilityLabel(L10n.s("Receipt format"))
                    Button(isChecking ? L10n.s("Checking files…") : L10n.s("Check files now")) {
                        checkFiles()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isChecking || !isCurrent)
                    .help(L10n.s("Explicitly re-check recorded files without changing them."))
                    if isChecking {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(L10n.s("Checking files…"))
                    }
                    Spacer(minLength: 4)
                    Text(L10n.s("Exact export contents"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            receiptSection(content: content)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            cardDivider
            footer
        }
        .frame(minWidth: 460, idealWidth: 560, minHeight: 430, idealHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 34, height: 34)
                .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.s(isJob ? "Job receipt" : "Batch receipt"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                }
                Text(focusedReceipt == nil
                     ? L10n.s("Preview the exact local record before copying or saving it.")
                     : L10n.s("The selected file is summarized first; the export still contains the whole receipt."))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(L10n.s("Done")) { dismiss() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
                .help(L10n.s("Close"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private func selectedFileCard(_ focused: DropRecipeReceiptFocusedRow, rowText: String?) -> some View {
        let report = focused.report
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: receiptOutcomeSymbol(focused.row.outcome))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(receiptOutcomeTint(focused.row.outcome))
                    .frame(width: 30, height: 30)
                    .background(receiptOutcomeTint(focused.row.outcome).opacity(0.13),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.s("Selected file").uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                    Text(report.sourceName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        TagPill(text: receiptOutcomeTitle(focused.row.outcome),
                                tint: receiptOutcomeTint(focused.row.outcome),
                                icon: receiptOutcomeSymbol(focused.row.outcome))
                        verificationBadge(focused.row.verification)
                        if let partIndex = focused.partIndex {
                            TagPill(text: L10n.f("Part %lld", partIndex), tint: accentColor)
                        }
                    }
                }
                Spacer(minLength: 6)
            }
            if let outputLine = outputSummary(for: report) {
                Label(outputLine, systemImage: "arrow.right")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(outputLine)
            }
            Text(folderContext(for: report))
                .font(.system(size: 10))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(folderContext(for: report))
            Text(verificationExplanation(focused.row.verification))
                .font(.system(size: 10))
                .foregroundStyle(focused.row.verification == .notChecked ? Color.secondary : verificationTint(focused.row.verification))
                .fixedSize(horizontal: false, vertical: true)
            if let rowText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L10n.s("Focused row"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                    Text(rowText)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .help(rowText)
                    Spacer(minLength: 0)
                    Text(focused.row.key)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L10n.f("Focused receipt row %@", focused.row.key))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.f("Receipt for %@", report.sourceName))
    }

    private func receiptSection(content: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(L10n.s("Full receipt"), systemImage: "doc.plaintext")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 4)
                Text(L10n.s("Exact export contents"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            DropRecipeReceiptTextSurface(
                content: content,
                focusedRow: focusedReceiptRow,
                format: format
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
            .accessibilityLabel(L10n.s("Full receipt"))
            .accessibilityHint(L10n.s("Exact export contents"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 10) {
            if let notice {
                Label(notice, systemImage: notice == L10n.s("Receipt copied") || notice == L10n.s("Receipt saved")
                      ? "checkmark.circle.fill" : "info.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(notice == L10n.s("Receipt copied") || notice == L10n.s("Receipt saved")
                                     ? accentColor : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(notice)
            } else {
                Text(L10n.s(isJob ? "Exports the whole job receipt" : "Exports the whole batch receipt"))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Button(L10n.s("Save receipt…")) { saveReceipt() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isCurrent)
            Button(L10n.s("Copy receipt")) { copyReceipt() }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .controlSize(.small)
                .disabled(!isCurrent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func outputSummary(for report: DropRecipeItemReport) -> String? {
        guard case .succeeded(let outputURL, let width, let height) = report.status else { return nil }
        return L10n.f("%@ · %lld×%lld", outputURL.lastPathComponent, width, height)
    }

    private func folderContext(for report: DropRecipeItemReport) -> String {
        var pieces: [String] = []
        let sourceParent = report.sourceURL.deletingLastPathComponent().lastPathComponent
        if !sourceParent.isEmpty { pieces.append(sourceParent) }
        if case .succeeded(let outputURL, _, _) = report.status {
            let outputParent = outputURL.deletingLastPathComponent().lastPathComponent
            if !outputParent.isEmpty { pieces.append("→ \(outputParent)") }
        }
        return pieces.joined(separator: " · ")
    }

    private func verificationBadge(_ verification: DropRecipeBatchReceipt.Verification) -> some View {
        Label(verificationTitle(verification), systemImage: verificationSymbol(verification))
            .font(.system(size: 9.5, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(verificationTint(verification))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(verificationTint(verification).opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(verificationTint(verification).opacity(0.36), lineWidth: 1))
            .clipShape(Capsule())
    }

    private func verificationTitle(_ verification: DropRecipeBatchReceipt.Verification) -> String {
        switch verification {
        case .notChecked: return L10n.s("Not checked")
        case .verifiedNow: return L10n.s("Verified now")
        case .missingNow: return L10n.s("Missing now")
        case .replacedNow: return L10n.s("Replaced now")
        case .unverifiableNow: return L10n.s("Unverifiable now")
        case .notApplicable: return L10n.s("Not applicable")
        }
    }

    private func verificationSymbol(_ verification: DropRecipeBatchReceipt.Verification) -> String {
        switch verification {
        case .notChecked: return "questionmark.circle"
        case .verifiedNow: return "checkmark.shield"
        case .missingNow: return "exclamationmark.triangle"
        case .replacedNow: return "arrow.triangle.2.circlepath"
        case .unverifiableNow: return "questionmark.folder"
        case .notApplicable: return "minus.circle"
        }
    }

    private func verificationTint(_ verification: DropRecipeBatchReceipt.Verification) -> Color {
        switch verification {
        case .notChecked: return Color.secondary
        case .verifiedNow: return accentColor
        case .missingNow, .replacedNow, .unverifiableNow: return warningColor
        case .notApplicable: return Color.secondary
        }
    }

    private func verificationExplanation(_ verification: DropRecipeBatchReceipt.Verification) -> String {
        switch verification {
        case .notChecked:
            return L10n.s("Files have not been re-checked. The archived outcome is not proof that they still exist.")
        case .verifiedNow:
            return L10n.s("The recorded file identity was verified by the explicit check.")
        case .missingNow:
            return L10n.s("The explicit check could not find this recorded file.")
        case .replacedNow:
            return L10n.s("The explicit check found a different file at the recorded location.")
        case .unverifiableNow:
            return L10n.s("The explicit check could not verify this recorded file.")
        case .notApplicable:
            return L10n.s("This row has no file verification to perform.")
        }
    }

    private func receiptOutcomeTitle(_ outcome: DropRecipeBatchReceipt.Outcome) -> String {
        switch outcome {
        case .completed: return L10n.s("Completed")
        case .failed: return L10n.s("Failed")
        case .skipped: return L10n.s("Skipped")
        case .cancelled: return L10n.s("Cancelled")
        case .notRun: return L10n.s("Not run")
        case .unconfirmed: return L10n.s("Unconfirmed")
        case .unrecorded: return L10n.s("Unrecorded")
        case .notInPart: return L10n.s("Not in part")
        }
    }

    private func receiptOutcomeSymbol(_ outcome: DropRecipeBatchReceipt.Outcome) -> String {
        switch outcome {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "minus.circle.fill"
        case .cancelled: return "stop.circle"
        case .notRun: return "clock"
        case .unconfirmed: return "questionmark.circle.fill"
        case .unrecorded: return "doc.questionmark"
        case .notInPart: return "square.dashed"
        }
    }

    private func receiptOutcomeTint(_ outcome: DropRecipeBatchReceipt.Outcome) -> Color {
        switch outcome {
        case .completed: return accentColor
        case .failed: return Color(nsColor: .systemRed)
        case .skipped, .cancelled, .notRun, .unconfirmed, .unrecorded, .notInPart: return warningColor
        }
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
        let snapshots = effectiveLiveSnapshots
        let checked = checkedAt
        let selectedFormat = format
        Task { @MainActor in
            let outcome = await DropRecipeReceiptExporter.save(
                request: request,
                historyStore: historyStore,
                liveSnapshot: snapshots?[request.batch.id],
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

struct DropRecipeReceiptTextSurface: NSViewRepresentable {
    let content: String
    let focusedRow: DropRecipeBatchReceipt.Row?
    let format: DropRecipeReceiptFormat

    final class Coordinator {
        var content: String?
        var focusKey: String?
        var format: DropRecipeReceiptFormat?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let focusKey = focusedRow.map { "\($0.kind.rawValue):\($0.key)" }
        guard context.coordinator.content != content
            || context.coordinator.focusKey != focusKey
            || context.coordinator.format != format else { return }

        let attributed = NSMutableAttributedString(string: content, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ])
        var targetRange: NSRange?
        if let focusedRow,
           let lineRange = DropRecipeReceiptRowLocator.lineRange(in: content, row: focusedRow, format: format) {
            let range = NSRange(lineRange, in: content)
            attributed.addAttributes([
                .backgroundColor: NSColor.systemTeal.withAlphaComponent(0.28),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: NSColor.systemTeal,
            ], range: range)
            targetRange = range
        }
        textView.textStorage?.setAttributedString(attributed)
        context.coordinator.content = content
        context.coordinator.focusKey = focusKey
        context.coordinator.format = format

        if let targetRange {
            scroll(textView, to: targetRange)
        }
    }

    private func scroll(_ textView: NSTextView, to range: NSRange) {
        DispatchQueue.main.async { [weak textView] in
            guard let textView, let container = textView.textContainer else { return }
            textView.layoutManager?.ensureLayout(for: container)
            textView.scrollRangeToVisible(range)
        }
    }
}

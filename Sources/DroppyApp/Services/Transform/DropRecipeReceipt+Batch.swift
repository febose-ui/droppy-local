import AppKit
import Foundation

struct DropRecipeBatchReceipt: Equatable, Sendable {
    enum RowKind: String, Sendable {
        case file
        case skipSummary = "skip_summary"
        case omission
        case unapproved
    }

    enum Outcome: String, Sendable {
        case completed
        case failed
        case skipped
        case cancelled
        case notRun = "not_run"
        case unconfirmed
        case unrecorded
        case notInPart = "not_in_part"
    }

    enum Verification: String, Sendable {
        case notChecked = "not_checked"
        case verifiedNow = "verified_now"
        case missingNow = "missing_now"
        case replacedNow = "replaced_now"
        case unverifiableNow = "unverifiable_now"
        case notApplicable = "not_applicable"
    }

    struct Row: Equatable, Sendable {
        let kind: RowKind
        let key: String
        let source: String
        let output: String
        let outcome: Outcome
        let detail: String
        let renamed: Bool
        let count: Int
        let verification: Verification
    }

    struct Warning: Equatable, Sendable {
        let key: String
        let message: String
    }

    struct Counts: Equatable, Sendable {
        let completed: Int
        let failed: Int
        let skipped: Int
        let cancelled: Int
        let notRun: Int
        let unconfirmed: Int
        let recordedReports: Int
        let summarizedSkips: Int
        let unrecordedReports: Int
        /// Deferred-ready count of the proven terminal part; nil when the
        /// record didn't capture it or the job's order/coverage is unproven —
        /// never a guessed remainder.
        let unapprovedReady: Int?
        let inputCount: Int?
    }

    let batchID: UUID
    let finishedAt: Date
    let recipeID: UUID
    let recipeName: String
    let maxEdge: Int
    let outputFormat: String
    let quality: Double
    let suffix: String
    let status: String
    let counts: Counts
    let rows: [Row]
    let warnings: [Warning]
    let checkedFiles: Bool
    let checkedAt: Date?
    let recordSource: String

    init(batch: DropRecipeBatchRecord,
         liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot? = nil,
         checkedAt: Date? = nil,
         recordSource: String = "batch_record") {
        batchID = batch.id
        finishedAt = batch.finishedAt
        recipeID = batch.recipe.id
        recipeName = batch.recipe.name
        maxEdge = batch.recipe.maxEdge
        outputFormat = batch.recipe.outputFormat.rawValue
        quality = batch.recipe.quality
        suffix = batch.recipe.suffix
        status = batch.completionState.rawValue
        counts = Counts(
            completed: batch.succeededCount,
            failed: batch.failedCount,
            skipped: batch.skippedCount,
            cancelled: batch.cancelledCount,
            notRun: batch.notAttemptedCount,
            unconfirmed: batch.unconfirmedCount,
            recordedReports: batch.reports.count,
            summarizedSkips: batch.summarizedSkipCount,
            unrecordedReports: batch.unknownReportCount,
            unapprovedReady: batch.unapprovedReadyCount ?? 0,
            inputCount: batch.inputCount
        )
        rows = Self.rows(for: batch, liveSnapshot: liveSnapshot)
        warnings = Self.warnings(for: batch, liveSnapshot: liveSnapshot)
        checkedFiles = liveSnapshot != nil
        self.checkedAt = checkedFiles ? checkedAt : nil
        self.recordSource = recordSource
    }

    func content(format: DropRecipeReceiptFormat) -> String {
        format == .csv ? csv() : text()
    }

    private func text() -> String {
        var lines = ["droppy_batch_receipt=1"] + metadataTextLines()
        lines.append("rows_begin")
        lines += rowTextLines()
        lines.append("rows_end")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Key=value field lines shared by the standalone document and by job
    /// receipt part sections.
    func metadataTextLines() -> [String] {
        var lines = [
            "record_source=\(recordSource)",
            "batch_id=\(batchID.uuidString)",
            "finished_at=\(Self.timestamp(finishedAt))",
            "status=\(status)",
            "recipe_id=\(recipeID.uuidString)",
            "recipe_name=\(Self.safeText(recipeName))",
            "recipe_max_edge=\(maxEdge)",
            "recipe_output_format=\(outputFormat)",
            "recipe_quality=\(quality)",
            "recipe_suffix=\(Self.safeText(suffix))",
            "verification_scope=\(checkedFiles ? "explicit_user_check" : "none")",
        ]
        if let checkedAt {
            lines.append("files_checked_at=\(Self.timestamp(checkedAt))")
        }
        lines += [
            "inputs=\(counts.inputCount.map(String.init) ?? "unknown")",
            "completed=\(counts.completed)",
            "failed=\(counts.failed)",
            "skipped=\(counts.skipped)",
            "cancelled=\(counts.cancelled)",
            "not_run=\(counts.notRun)",
            "unconfirmed=\(counts.unconfirmed)",
            "recorded_reports=\(counts.recordedReports)",
            "summarized_skips=\(counts.summarizedSkips)",
            "unrecorded_reports=\(counts.unrecordedReports)",
            "unapproved_ready=\(counts.unapprovedReady.map(String.init) ?? "unknown")",
        ]
        for warning in warnings {
            lines.append("warning_\(warning.key)=\(Self.safeText(warning.message))")
        }
        return lines
    }

    /// One rendered line per receipt row, in archive order.
    func rowTextLines() -> [String] {
        rows.map { row in
            [
                "\(row.key).\(row.kind.rawValue)",
                "outcome=\(row.outcome.rawValue)",
                "source=\(Self.safeText(row.source))",
                "output=\(Self.safeText(row.output))",
                "detail=\(Self.safeText(row.detail))",
                "renamed=\(row.renamed)",
                "count=\(row.count)",
                "verification=\(row.verification.rawValue)",
            ].joined(separator: " ")
        }
    }

    private func csv() -> String {
        var lines = ["record_type,key,value,source,output,outcome,detail,renamed,count,verification"]
        lines += metadataCSVLines()
        lines += rowCSVLines()
        return lines.joined(separator: "\n") + "\n"
    }

    /// record_type/key/value rows for the batch fields, warnings included.
    func metadataCSVLines() -> [String] {
        var lines: [String] = []
        func append(_ fields: [String]) {
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        append(["batch", "batch_id", batchID.uuidString, "", "", "", "", "", "", ""])
        append(["batch", "record_source", recordSource, "", "", "", "", "", "", ""])
        append(["batch", "finished_at", Self.timestamp(finishedAt), "", "", "", "", "", "", ""])
        append(["batch", "status", status, "", "", "", "", "", "", ""])
        append(["batch", "recipe_name", recipeName, "", "", "", "", "", "", ""])
        append(["batch", "recipe_max_edge", String(maxEdge), "", "", "", "", "", "", ""])
        append(["batch", "recipe_output_format", outputFormat, "", "", "", "", "", "", ""])
        append(["batch", "recipe_quality", String(quality), "", "", "", "", "", "", ""])
        append(["batch", "recipe_suffix", suffix, "", "", "", "", "", "", ""])
        append(["batch", "verification_scope", checkedFiles ? "explicit_user_check" : "none", "", "", "", "", "", "", ""])
        if let checkedAt {
            append(["batch", "files_checked_at", Self.timestamp(checkedAt), "", "", "", "", "", "", ""])
        }
        append(["count", "inputs", counts.inputCount.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        append(["count", "completed", String(counts.completed), "", "", "", "", "", "", ""])
        append(["count", "failed", String(counts.failed), "", "", "", "", "", "", ""])
        append(["count", "skipped", String(counts.skipped), "", "", "", "", "", "", ""])
        append(["count", "cancelled", String(counts.cancelled), "", "", "", "", "", "", ""])
        append(["count", "not_run", String(counts.notRun), "", "", "", "", "", "", ""])
        append(["count", "unconfirmed", String(counts.unconfirmed), "", "", "", "", "", "", ""])
        append(["count", "recorded_reports", String(counts.recordedReports), "", "", "", "", "", "", ""])
        append(["count", "summarized_skips", String(counts.summarizedSkips), "", "", "", "", "", "", ""])
        append(["count", "unrecorded_reports", String(counts.unrecordedReports), "", "", "", "", "", "", ""])
        append(["count", "unapproved_ready", counts.unapprovedReady.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        for warning in warnings {
            append(["warning", warning.key, warning.message, "", "", "", "", "", "", ""])
        }
        return lines
    }

    /// One CSV record per receipt row, in archive order.
    func rowCSVLines() -> [String] {
        rows.map { row in
            [
                row.kind.rawValue,
                row.key,
                "",
                row.source,
                row.output,
                row.outcome.rawValue,
                row.detail,
                row.renamed ? "true" : "false",
                String(row.count),
                row.verification.rawValue,
            ].map(Self.csvField).joined(separator: ",")
        }
    }

    static func rows(for batch: DropRecipeBatchRecord,
                     liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot?) -> [Row] {
        var rows = batch.reports.enumerated().map { index, report in
            row(for: report, number: index + 1, batch: batch, liveSnapshot: liveSnapshot)
        }
        if let skips = batch.summarizedSkips {
            for reason in DropRecipeSkipReason.allCases {
                guard let count = skips[reason], count > 0 else { continue }
                rows.append(Row(
                    kind: .skipSummary,
                    key: "skip_summary_\(reason.rawValue)",
                    source: "",
                    output: "",
                    outcome: .skipped,
                    detail: reason.rawValue,
                    renamed: false,
                    count: count,
                    verification: .notApplicable
                ))
            }
        }
        if batch.unknownReportCount > 0 {
            rows.append(Row(
                kind: .omission,
                key: "unrecorded_files",
                source: "",
                output: "",
                outcome: .unrecorded,
                detail: "\(batch.unknownReportCount) files are not recorded in this older record.",
                renamed: false,
                count: batch.unknownReportCount,
                verification: .notApplicable
            ))
        }
        if let unapproved = batch.unapprovedReadyCount, unapproved > 0 {
            rows.append(Row(
                kind: .unapproved,
                key: "unapproved_ready",
                source: "",
                output: "",
                outcome: .notInPart,
                detail: "Ready files staged outside this approved part.",
                renamed: false,
                count: unapproved,
                verification: .notApplicable
            ))
        }
        return rows
    }

    private static func row(for report: DropRecipeItemReport, number: Int,
                            batch: DropRecipeBatchRecord,
                            liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot?) -> Row {
        let key = String(format: "%03d", number)
        let source = safeText(report.sourceName)
        switch report.status {
        case .succeeded(let outputURL, let width, let height):
            let output = safeText(outputURL.lastPathComponent)
            let expectedStem = DropRecipePlanner.outputStem(for: report.sourceURL, suffix: batch.recipe.suffix)
            let actualStem = outputURL.deletingPathExtension().lastPathComponent
            return Row(
                kind: .file,
                key: key,
                source: source,
                output: output,
                outcome: .completed,
                detail: "\(width)x\(height)",
                renamed: actualStem != expectedStem,
                count: 1,
                verification: liveSnapshot == nil ? .notChecked : verification(liveSnapshot?.outputStatuses[report.id])
            )
        case .skipped(let reason):
            return Row(kind: .file, key: key, source: source, output: "", outcome: .skipped,
                       detail: safeText(reason), renamed: false, count: 1, verification: .notApplicable)
        case .failed(let reason):
            return Row(kind: .file, key: key, source: source, output: "", outcome: .failed,
                       detail: safeText(reason), renamed: false, count: 1,
                       verification: liveSnapshot == nil ? .notChecked : verification(liveSnapshot?.failedSourceStatuses[report.id]))
        case .cancelled:
            return Row(kind: .file, key: key, source: source, output: "", outcome: .cancelled,
                       detail: "", renamed: false, count: 1, verification: .notApplicable)
        case .notAttempted:
            return Row(kind: .file, key: key, source: source, output: "", outcome: .notRun,
                       detail: "", renamed: false, count: 1,
                       verification: liveSnapshot == nil ? .notChecked : verification(liveSnapshot?.notAttemptedSourceStatuses[report.id]))
        case .unconfirmed, .inProgress:
            return Row(kind: .file, key: key, source: source, output: "", outcome: .unconfirmed,
                       detail: "", renamed: false, count: 1, verification: .notApplicable)
        }
    }

    private static func verification(_ status: DropRecipeHistoryVerification.FileStatus?) -> Verification {
        switch status {
        case .verified: .verifiedNow
        case .missing: .missingNow
        case .replaced: .replacedNow
        case .unverifiable, .none: .unverifiableNow
        }
    }

    private static func warnings(for batch: DropRecipeBatchRecord,
                                 liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot?) -> [Warning] {
        var warnings: [Warning] = []
        if batch.mayBeLegacyTruncated {
            warnings.append(Warning(
                key: "legacy_truncation",
                message: "This older record may be incomplete. History previously kept at most \(DropRecipeHistoryStore.maxReportsPerBatch) files."
            ))
        }
        if batch.unknownReportCount > 0 {
            warnings.append(Warning(
                key: "unrecorded_reports",
                message: "\(batch.unknownReportCount) files are not recorded in this older record."
            ))
        }
        if !batch.hasValidCoverage {
            warnings.append(Warning(
                key: "invalid_coverage",
                message: "This record's coverage is invalid; counts may be unreliable."
            ))
        }
        if let unapproved = batch.unapprovedReadyCount, unapproved > 0 {
            warnings.append(Warning(
                key: "unapproved_ready",
                message: "\(unapproved) ready files were staged outside this approved part."
            ))
        }
        if liveSnapshot == nil {
            warnings.append(Warning(
                key: "files_not_checked",
                message: "No current files were checked for this receipt. Archived outcomes are not proof that files still exist."
            ))
        }
        return warnings
    }

    static func timestamp(_ date: Date) -> String {
        FastISO8601.string(from: date, fractionalSeconds: false)
    }

    static func safeText(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 9:
                result.append(" ")
            case 10:
                result.append("\\n")
            case 13:
                result.append("\\r")
            case 0..<32, 127, 128...159:
                continue
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    static func csvField(_ raw: String) -> String {
        var value = safeText(raw)
        let probe = value.drop(while: { $0 == " " })
        if let first = probe.first, "=+-@".contains(first) {
            value = "'" + value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

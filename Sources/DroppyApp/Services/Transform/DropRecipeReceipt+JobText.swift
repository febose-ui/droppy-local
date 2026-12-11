import Foundation

extension DropRecipeJobReceipt {
    /// "none" for proven-empty, "unknown" when coverage can't be assessed,
    /// otherwise the comma-separated proven-missing positions.
    private static func missingPartsText(_ missing: [Int]?) -> String {
        guard let missing else { return "unknown" }
        return missing.isEmpty ? "none" : missing.map(String.init).joined(separator: ",")
    }

    func text() -> String {
        var lines = [
            "droppy_job_receipt=1",
            "record_source=\(recordSource)",
            "job_root_batch_id=\(jobID.uuidString)",
            "job_status=\(status)",
            "job_parts=\(partCount)",
            "job_coverage_proven=\(coverageProven)",
            "job_missing_parts=\(Self.missingPartsText(missingPartIndices))",
            "finished_at=\(DropRecipeBatchReceipt.timestamp(finishedAt))",
            "recipe_id=\(recipeID.uuidString)",
            "recipe_name=\(DropRecipeBatchReceipt.safeText(recipeName))",
            "verification_scope=\(checkedFiles ? "explicit_user_check" : "none")",
        ]
        if let checkedAt {
            lines.append("files_checked_at=\(DropRecipeBatchReceipt.timestamp(checkedAt))")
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
            lines.append("warning_\(warning.key)=\(DropRecipeBatchReceipt.safeText(warning.message))")
        }
        lines.append("parts_begin")
        for part in parts {
            lines.append("part_\(part.index)_begin")
            lines.append("part_index=\(part.index)")
            lines += part.receipt.metadataTextLines()
            lines.append("part_\(part.index)_rows_begin")
            for row in part.rows {
                lines.append([
                    "\(row.key).\(row.kind.rawValue)",
                    "outcome=\(row.outcome.rawValue)",
                    "source=\(DropRecipeBatchReceipt.safeText(row.source))",
                    "output=\(DropRecipeBatchReceipt.safeText(row.output))",
                    "detail=\(DropRecipeBatchReceipt.safeText(row.detail))",
                    "renamed=\(row.renamed)",
                    "count=\(row.count)",
                    "verification=\(row.verification.rawValue)",
                ].joined(separator: " "))
            }
            lines.append("part_\(part.index)_rows_end")
            lines.append("part_\(part.index)_end")
        }
        lines.append("parts_end")
        return lines.joined(separator: "\n") + "\n"
    }

    func csv() -> String {
        var lines = ["record_type,key,value,source,output,outcome,detail,renamed,count,verification"]
        func append(_ fields: [String]) {
            lines.append(fields.map(DropRecipeBatchReceipt.csvField).joined(separator: ","))
        }
        append(["job", "job_root_batch_id", jobID.uuidString, "", "", "", "", "", "", ""])
        append(["job", "record_source", recordSource, "", "", "", "", "", "", ""])
        append(["job", "job_status", status, "", "", "", "", "", "", ""])
        append(["job", "job_parts", String(partCount), "", "", "", "", "", "", ""])
        append(["job", "coverage_proven", coverageProven ? "true" : "false", "", "", "", "", "", "", ""])
        append(["job", "missing_parts", Self.missingPartsText(missingPartIndices), "", "", "", "", "", "", ""])
        append(["job", "finished_at", DropRecipeBatchReceipt.timestamp(finishedAt), "", "", "", "", "", "", ""])
        append(["job", "recipe_name", recipeName, "", "", "", "", "", "", ""])
        append(["job", "verification_scope", checkedFiles ? "explicit_user_check" : "none", "", "", "", "", "", "", ""])
        if let checkedAt {
            append(["job", "files_checked_at", DropRecipeBatchReceipt.timestamp(checkedAt), "", "", "", "", "", "", ""])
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
        for part in parts {
            let prefix = "p\(part.index)."
            append(["part", "\(prefix)index", String(part.index), "", "", "", "", "", "", ""])
            appendPartMetadata(part, prefix: prefix, append: append)
            for row in part.rows {
                append([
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
                ])
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Emits one part's field records with `p<n>.` key prefixes. Built from the
    /// same values as `metadataCSVLines` so both formats stay in lockstep.
    private func appendPartMetadata(
        _ part: Part,
        prefix: String,
        append: ([String]) -> Void
    ) {
        let receipt = part.receipt
        append(["part", "\(prefix)batch_id", receipt.batchID.uuidString, "", "", "", "", "", "", ""])
        append(["part", "\(prefix)finished_at", DropRecipeBatchReceipt.timestamp(receipt.finishedAt), "", "", "", "", "", "", ""])
        append(["part", "\(prefix)status", receipt.status, "", "", "", "", "", "", ""])
        append(["part", "\(prefix)recipe_name", receipt.recipeName, "", "", "", "", "", "", ""])
        append(["count", "\(prefix)inputs", receipt.counts.inputCount.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        append(["count", "\(prefix)completed", String(receipt.counts.completed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)failed", String(receipt.counts.failed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)skipped", String(receipt.counts.skipped), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)cancelled", String(receipt.counts.cancelled), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)not_run", String(receipt.counts.notRun), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unconfirmed", String(receipt.counts.unconfirmed), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)recorded_reports", String(receipt.counts.recordedReports), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)summarized_skips", String(receipt.counts.summarizedSkips), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unrecorded_reports", String(receipt.counts.unrecordedReports), "", "", "", "", "", "", ""])
        append(["count", "\(prefix)unapproved_ready", receipt.counts.unapprovedReady.map(String.init) ?? "unknown", "", "", "", "", "", "", ""])
        for warning in receipt.warnings {
            append(["part_warning", "\(prefix)\(warning.key)", warning.message, "", "", "", "", "", "", ""])
        }
    }
}

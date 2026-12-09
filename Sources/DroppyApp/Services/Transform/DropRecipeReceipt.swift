import AppKit
import Foundation

struct DropRecipeReceiptRowFocus: Equatable, Sendable {
    let batchID: UUID
    let reportID: UUID
}

struct DropRecipeReceiptFocusedRow: Equatable, Sendable {
    let batchID: UUID
    let reportID: UUID
    let row: DropRecipeBatchReceipt.Row
    let report: DropRecipeItemReport
    let partIndex: Int?
}

struct DropRecipeReceiptRequest: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case runSummary
        case archive
    }

    let source: Source
    /// The batch this receipt is anchored on: the single batch, or the job
    /// root when `jobBatches` is set.
    let batch: DropRecipeBatchRecord
    /// Ordered job members (root first) when this is a combined multipart job
    /// receipt; nil for a single-batch receipt.
    let jobBatches: [DropRecipeBatchRecord]?
    let archiveRevision: Int?
    let rowFocus: DropRecipeReceiptRowFocus?

    var id: String {
        [
            batch.id.uuidString,
            jobBatches == nil ? "batch" : "job",
            rowFocus?.batchID.uuidString ?? "none",
            rowFocus?.reportID.uuidString ?? "none",
        ].joined(separator: ":")
    }

    static func summary(_ summary: DropRecipeSummary) -> Self? {
        guard let batch = DropRecipeBatchRecord(summary: summary) else { return nil }
        return Self(source: .runSummary, batch: batch, jobBatches: nil, archiveRevision: nil, rowFocus: nil)
    }

    static func archive(_ batch: DropRecipeBatchRecord, revision: Int, focusing reportID: UUID? = nil) -> Self {
        Self(source: .archive, batch: batch, jobBatches: nil, archiveRevision: revision,
             rowFocus: reportID.map { DropRecipeReceiptRowFocus(batchID: batch.id, reportID: $0) })
    }

    /// Combined receipt over every archived part proven to belong to the same
    /// user-approved multipart job, resolved from persisted `jobID` linkage
    /// only. `batch` may be the root or any member; the result is always the
    /// canonical root-first ordering so every entry point renders identically.
    static func job(root: DropRecipeBatchRecord, members: [DropRecipeBatchRecord], revision: Int,
                    focusing rowFocus: DropRecipeReceiptRowFocus? = nil) -> Self {
        Self(source: .archive, batch: root, jobBatches: [root] + members, archiveRevision: revision,
             rowFocus: rowFocus)
    }

    var recordSource: String { source == .runSummary ? "run_summary" : "archive" }

    /// Every archived record this receipt depends on.
    var requiredBatches: [DropRecipeBatchRecord] { jobBatches ?? [batch] }

    func focusedRow(liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot]? = nil)
        -> DropRecipeReceiptFocusedRow? {
        guard let rowFocus else { return nil }
        if let members = jobBatches {
            guard let batch = members.first(where: { $0.id == rowFocus.batchID }),
                  let reportIndex = batch.reports.firstIndex(where: { $0.id == rowFocus.reportID }) else { return nil }
            let job = DropRecipeJobReceipt(members: members, liveSnapshots: liveSnapshots,
                                           checkedAt: nil, recordSource: recordSource)
            guard let part = job.parts.first(where: { $0.receipt.batchID == batch.id }),
                  part.rows.indices.contains(reportIndex) else { return nil }
            return DropRecipeReceiptFocusedRow(
                batchID: rowFocus.batchID,
                reportID: rowFocus.reportID,
                row: part.rows[reportIndex],
                report: batch.reports[reportIndex],
                partIndex: part.index
            )
        }
        guard rowFocus.batchID == batch.id,
              let reportIndex = batch.reports.firstIndex(where: { $0.id == rowFocus.reportID }) else { return nil }
        let rows = DropRecipeBatchReceipt.rows(for: batch, liveSnapshot: liveSnapshots?[batch.id])
        guard rows.indices.contains(reportIndex) else { return nil }
        return DropRecipeReceiptFocusedRow(
            batchID: rowFocus.batchID,
            reportID: rowFocus.reportID,
            row: rows[reportIndex],
            report: batch.reports[reportIndex],
            partIndex: nil
        )
    }

    @MainActor
    func isCurrent(in historyStore: DropRecipeHistoryStore) -> Bool {
        guard let archiveRevision else { return true }
        return historyStore.archiveRevision == archiveRevision
            && requiredBatches.allSatisfy { wanted in
                historyStore.batches.contains { $0 == wanted }
            }
    }
}

enum DropRecipeReceiptRowLocator {
    static func lineRange(in content: String, row: DropRecipeBatchReceipt.Row,
                          format: DropRecipeReceiptFormat) -> Range<String.Index>? {
        let prefix: String
        switch format {
        case .text:
            prefix = "\(row.key).\(row.kind.rawValue) "
        case .csv:
            prefix = "\(DropRecipeBatchReceipt.csvField(row.kind.rawValue)),\(DropRecipeBatchReceipt.csvField(row.key)),"
        }
        var lineStart = content.startIndex
        while lineStart < content.endIndex {
            let lineEnd = content[lineStart...].firstIndex(of: "\n") ?? content.endIndex
            if content[lineStart..<lineEnd].hasPrefix(prefix) {
                return lineStart..<lineEnd
            }
            guard lineEnd < content.endIndex else { break }
            lineStart = content.index(after: lineEnd)
        }
        return nil
    }
}

enum DropRecipeReceiptFormat: String, CaseIterable, Sendable {
    case text
    case csv

    var fileExtension: String { self == .csv ? "csv" : "txt" }
}


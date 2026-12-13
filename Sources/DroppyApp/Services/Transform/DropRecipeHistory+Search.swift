import CryptoKit
import Darwin
import Foundation

/// Snapshot-only search over the already loaded Recent archive. This model
/// deliberately performs no filesystem work: names are clues for the user,
/// while every action revalidates identity at the point of use.
enum DropRecipeRecentSearchFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case completed
    case failed
    case unconfirmed
    case pending
}

enum DropRecipeRecentSearchOutcome: Equatable, Sendable {
    case completed
    case failed
    case unconfirmed
    case pending
    case skipped
    case cancelled

    init(_ status: DropRecipeItemReport.Status) {
        switch status {
        case .succeeded: self = .completed
        case .failed: self = .failed
        case .unconfirmed, .inProgress: self = .unconfirmed
        case .notAttempted: self = .pending
        case .skipped: self = .skipped
        case .cancelled: self = .cancelled
        }
    }

    var isIncludedInAll: Bool { true }

    func matches(_ filter: DropRecipeRecentSearchFilter) -> Bool {
        switch (filter, self) {
        case (.all, _): return true
        case (.completed, .completed), (.failed, .failed),
             (.unconfirmed, .unconfirmed), (.pending, .pending): return true
        default: return false
        }
    }
}

struct DropRecipeRecentSearchMatch: Identifiable, Equatable, Sendable {
    let batchID: UUID
    let report: DropRecipeItemReport
    let outcome: DropRecipeRecentSearchOutcome
    let outputName: String?
    let matchedOutput: Bool

    var id: String { "\(batchID.uuidString)-\(report.id.uuidString)" }
}

struct DropRecipeRecentSearchGroup: Identifiable, Equatable, Sendable {
    let batch: DropRecipeBatchRecord
    var matches: [DropRecipeRecentSearchMatch]
    let totalMatchCount: Int

    var id: UUID { batch.id }
}

struct DropRecipeRecentSearchResults: Equatable, Sendable {
    /// Rows inspected to produce the exact count. Tests use this as the
    /// contention-proof complexity guard for large archives.
    let scannedRowCount: Int
    let groups: [DropRecipeRecentSearchGroup]
    let totalMatchCount: Int
    let shownMatchCount: Int
    let hasLegacyOmissionsInMatches: Bool
    let hasLegacyOmissionsInSnapshot: Bool

    var omittedMatchCount: Int { totalMatchCount - shownMatchCount }
}

/// Name-normalized, in-memory projection of one immutable Recent snapshot.
/// It is built only when search is explicitly opened (or the open snapshot is
/// replaced) and is discarded with that view state; it is not a persisted index.
struct DropRecipeRecentSearchSnapshot: Sendable {
    struct Row: Sendable {
        let report: DropRecipeItemReport
        let outcome: DropRecipeRecentSearchOutcome
        let outputName: String?
        let normalizedSource: String
        let normalizedOutput: String?
    }

    struct BatchRows: Sendable {
        let batch: DropRecipeBatchRecord
        let rows: [Row]
    }

    let batches: [DropRecipeBatchRecord]
    let rowGroups: [BatchRows]
    let hasLegacyOmissionsInSnapshot: Bool

    init(batches: [DropRecipeBatchRecord]) {
        self.batches = batches
        self.rowGroups = batches.map { batch in
            BatchRows(batch: batch, rows: batch.reports.map { report in
                var outputName: String?
                if case .succeeded(let url, _, _) = report.status {
                    outputName = url.lastPathComponent
                }
                return Row(
                    report: report,
                    outcome: DropRecipeRecentSearchOutcome(report.status),
                    outputName: outputName,
                    normalizedSource: DropRecipeRecentSearch.normalize(report.sourceName),
                    normalizedOutput: outputName.map(DropRecipeRecentSearch.normalize)
                )
            })
        }
        self.hasLegacyOmissionsInSnapshot = batches.contains(where: DropRecipeRecentSearch.hasLegacyOmissions)
    }

    func search(
        query: String,
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = DropRecipeRecentSearch.maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        let needle = DropRecipeRecentSearch.normalize(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else {
            return DropRecipeRecentSearchResults(scannedRowCount: 0, groups: [], totalMatchCount: 0, shownMatchCount: 0,
                hasLegacyOmissionsInMatches: false,
                hasLegacyOmissionsInSnapshot: hasLegacyOmissionsInSnapshot)
        }
        return collect(needle: needle, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches)
    }

    /// Job-results browsing: every retained row of the scoped batches, still
    /// outcome-filterable and display-bounded, still no filesystem work.
    func browse(
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = DropRecipeRecentSearch.maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        collect(needle: nil, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches)
    }

    private func collect(
        needle: String?,
        filter: DropRecipeRecentSearchFilter,
        maximumDisplayedMatches: Int
    ) -> DropRecipeRecentSearchResults {
        // Names and query are already case/diacritic folded. A literal
        // match needs no range conversion or locale work per filename.
        let bytes = needle.map { Array($0.utf8) }
        func containsNeedle(_ name: String) -> Bool {
            guard let needle, let bytes, !bytes.isEmpty else { return true }
            return name.utf8.withContiguousStorageIfAvailable { data in
                guard data.count >= bytes.count else { return false }
                return bytes.withUnsafeBufferPointer { query in
                    // Both buffers are nonempty and live for this call.
                    memmem(data.baseAddress!, data.count, query.baseAddress!, query.count) != nil
                }
            } ?? (name.range(of: needle, options: .literal) != nil)
        }

        var scanned = 0
        var total = 0
        var shown = 0
        var totalByBatch: [UUID: Int] = [:]
        var matchesByBatch: [UUID: [DropRecipeRecentSearchMatch]] = [:]
        var orderedIDs: [UUID] = []

        for group in rowGroups {
            var batchMatchCount = 0
            for row in group.rows where row.outcome.matches(filter) {
                scanned += 1
                let matched: Bool
                var matchedOutput = false
                if needle != nil {
                    let sourceMatches = containsNeedle(row.normalizedSource)
                    if !sourceMatches || shown < maximumDisplayedMatches, let output = row.normalizedOutput {
                        matchedOutput = containsNeedle(output)
                    }
                    matched = sourceMatches || matchedOutput
                } else {
                    matched = true
                }
                guard matched else { continue }
                total += 1
                batchMatchCount += 1
                if shown < maximumDisplayedMatches {
                    shown += 1
                    matchesByBatch[group.batch.id, default: []].append(DropRecipeRecentSearchMatch(
                        batchID: group.batch.id, report: row.report, outcome: row.outcome,
                        outputName: row.outputName, matchedOutput: matchedOutput
                    ))
                }
            }
            if batchMatchCount > 0 {
                totalByBatch[group.batch.id] = batchMatchCount
                orderedIDs.append(group.batch.id)
            }
        }

        let groups = orderedIDs.compactMap { id -> DropRecipeRecentSearchGroup? in
            guard let group = rowGroups.first(where: { $0.batch.id == id }),
                  let matches = matchesByBatch[id], !matches.isEmpty else { return nil }
            return DropRecipeRecentSearchGroup(batch: group.batch, matches: matches,
                                               totalMatchCount: totalByBatch[id] ?? matches.count)
        }
        return DropRecipeRecentSearchResults(scannedRowCount: scanned, groups: groups, totalMatchCount: total, shownMatchCount: shown,
            hasLegacyOmissionsInMatches: groups.contains { DropRecipeRecentSearch.hasLegacyOmissions($0.batch) },
            hasLegacyOmissionsInSnapshot: hasLegacyOmissionsInSnapshot)
    }
}

enum DropRecipeRecentSearch {
    /// Bounded row construction keeps broad queries responsive in the narrow
    /// runner. The exact omitted count is shown so matches are never silently
    /// discarded; the user can narrow the query or outcome to reach them.
    static let maximumDisplayedMatches = 200

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func search(
        batches: [DropRecipeBatchRecord],
        query: String,
        filter: DropRecipeRecentSearchFilter = .all,
        maximumDisplayedMatches: Int = maximumDisplayedMatches
    ) -> DropRecipeRecentSearchResults {
        DropRecipeRecentSearchSnapshot(batches: batches).search(
            query: query, filter: filter, maximumDisplayedMatches: maximumDisplayedMatches
        )
    }

    static func hasLegacyOmissions(_ batch: DropRecipeBatchRecord) -> Bool {
        batch.unknownReportCount > 0 || batch.mayBeLegacyTruncated
    }
}

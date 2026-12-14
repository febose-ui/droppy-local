import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeRecentSearchView {
    /// Durable successful rows eligible for Basket review from exactly the
    /// requested batch as represented in the current scoped archive. Legacy
    /// rows without output identity are omitted; callers outside the scope
    /// produce no fallback selection.
    static func basketReviewSelections(
        for batchID: UUID,
        in batches: [DropRecipeBatchRecord],
        archiveRevision: Int
    ) -> [DropRecipeRecentOutputSelection] {
        guard let batch = batches.first(where: { $0.id == batchID }) else { return [] }
        return batch.reports.compactMap { report in
            guard report.outputIdentity != nil,
                  case .succeeded = report.status else { return nil }
            return DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: archiveRevision)
        }
    }

    /// Turns an exact Recent-batch request into reviewable selection tokens.
    /// This never copies: the user still sees the output names and destination
    /// picker, can deselect rows, and must press the explicit add button. Rows
    /// outside the current job scope are ignored rather than substituted.
    func consumeBasketReviewRequest() {
        guard let batchID = basketReviewRequest.wrappedValue else { return }
        basketReviewRequest.wrappedValue = nil
        let selections = Self.basketReviewSelections(
            for: batchID, in: scopedBatches, archiveRevision: historyStore.archiveRevision
        )
        guard !selections.isEmpty else { return }
        selectedOutputs.removeAll { $0.batchID == batchID }
        selectedOutputs.append(contentsOf: selections)
        basketFeedback = nil
        query = ""
        filter = .completed
        isOpen = true
        searchFocused = false
        refreshDestinationContext()
        captureOutputSignets()
    }

    func open() {
        isOpen = true
        searchFocused = true
    }

    func close() {
        query = ""
        filter = .all
        isOpen = false
        searchFocused = false
        indexGeneration += 1
        searchSnapshot = nil
        indexedBatches = []
        selectedOutputs = []
        basketFeedback = nil
        basketAdditionInProgress = false
        selectedDestinationSlot = -1
        explicitDestinationTopology = nil
        destinationContext = nil
        jobScope = nil
        jobScopeNotice = nil
    }

    /// Opens the deliberate job-results scope for the job `batch` belongs to.
    /// Only persisted jobID linkage can open it; anything else is ignored.
    func openJobScope(batchID: UUID) {
        guard let batch = historyStore.batches.first(where: { $0.id == batchID }),
              let scope = DropRecipeJobResultsScope.open(for: batch, in: historyStore.batches) else { return }
        applyJobScope(scope)
    }

    func applyJobScope(_ scope: DropRecipeJobResultsScope) {
        jobScope = scope
        jobScopeNotice = nil
        selectedOutputs = []
        basketFeedback = nil
        isOpen = true
        searchFocused = true
    }

    /// Leaves the job scope for the ordinary whole-archive search. Selections
    /// made inside the scope are dropped with it — they were scoped clues.
    func exitJobScope() {
        jobScope = nil
        jobScopeNotice = nil
        selectedOutputs = []
        basketFeedback = nil
    }

    func resultCountSummary(_ searchResults: DropRecipeRecentSearchResults) -> String? {
        guard hasQuery || jobScope != nil else { return nil }
        if searchResults.omittedMatchCount > 0 {
            return L10n.f("%lld of %lld matches shown", searchResults.shownMatchCount, searchResults.totalMatchCount)
        }
        if searchResults.totalMatchCount == 1 { return L10n.s("1 match") }
        return L10n.f("%lld matches", searchResults.totalMatchCount)
    }

    func rebuildSearchIndex(for batches: [DropRecipeBatchRecord]) async {
        indexGeneration += 1
        let generation = indexGeneration
        let built = await StructuredOffMain.immediate(priority: .userInitiated) {
            DropRecipeRecentSearchSnapshot(batches: batches)
        }
        // Publish only while the built set is still the wanted one: the whole
        // archive normally, or the pinned job members while a scope is open.
        guard generation == indexGeneration, batches == scopedBatches else { return }
        indexedBatches = batches
        searchSnapshot = built
    }


}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    // MARK: - Staging, explicit failed retry, and execution

    /// Deliberate handoff of the exact current contents of one Basket slot.
    /// The item snapshot and topology are validated before anything is read;
    /// direct references keep their recorded identity so a same-path impostor
    /// is a changed input, while managed copies are legitimate readable files.
    @discardableResult
    func reviewBasketItems(
        store basketStore: ShelfTrayStore,
        expectedItems: [ShelfTrayStore.Item],
        topology: BasketSlotTopology,
        scope: BasketReviewScope = .basket,
        recipe chosenRecipe: DropRecipe?
    ) async -> BasketReviewHandoff {
        guard canReplaceStaging, stagedBatch == nil else { return .busy }
        // Loading draft/transfer state is part of the explicit invocation. It
        // suspends, so the exact Basket snapshot and topology are validated
        // only after it completes — never trusted from before the gap.
        await ensureDraftLoaded()
        guard canReplaceStaging, stagedBatch == nil else { return .busy }
        let draftOccupied: Bool
        switch draftState {
        case .saved, .unreadable: draftOccupied = true
        default: draftOccupied = false
        }
        guard !draftOccupied, !hasUnresolvedTransfer else { return .busy }
        guard topology == BasketSlotTopology.current(defaults: basketStore.defaultsDomain) else { return .changed }
        switch scope {
        case .basket:
            guard basketStore.items == expectedItems else { return .changed }
        case .file(let id, _):
            guard expectedItems.count == 1, expectedItems.first?.id == id,
                  basketStore.items.first(where: { $0.id == id }) == expectedItems.first else { return .changed }
        case .folder(let folderID, _):
            guard ShelfTrayStore.members(inFolder: folderID, from: basketStore.items) == expectedItems,
                  expectedItems.allSatisfy({ $0.folderID == folderID }) else { return .changed }
        }
        guard let chosenRecipe,
              let recipe = store.recipes.first(where: { $0.id == chosenRecipe.id }),
              recipe == chosenRecipe else { return .recipeChanged }
        guard !expectedItems.isEmpty else { return .empty }
        let generation = nextStagingGeneration()
        basketReviewWasCancelled = false
        isPreparingBasketReview = true
        // Stored in `basketReviewTask` and cancelled by close/replacement; detachment keeps synchronous staging/planning off the main actor.
        let work = Task.detached(priority: .userInitiated) { () -> (inputs: [DropRecipeInput], plan: DropRecipePlan)? in
            var inputs: [DropRecipeInput] = []
            inputs.reserveCapacity(expectedItems.count)
            for item in expectedItems {
                if Task.isCancelled { return nil }
                if item.copyFailed {
                    inputs.append(DropRecipeInput(url: item.url, copyFailed: true))
                } else if item.isDirectReference {
                    inputs.append(DropRecipeInput(url: item.url, capturedIdentity: item.fileID))
                } else {
                    inputs.append(contentsOf: DropRecipeInput.stage([item.url]))
                }
            }
            if Task.isCancelled { return nil }
            let planned = DropRecipePlanner.plan(recipe: recipe, inputs: inputs, verifyInputs: true)
            return Task.isCancelled ? nil : (inputs, planned)
        }
        basketReviewTask = work
        let result = await work.value
        let wasCancelled = basketReviewWasCancelled
        basketReviewTask = nil
        isPreparingBasketReview = false
        basketReviewWasCancelled = false
        if wasCancelled { return .cancelled }
        guard generation == stagingGeneration else { return .changed }
        guard let result else { return .cancelled }

        // The world may have changed while planning ran off the UI actor.
        // Refresh durable state and repeat every exact validation before the
        // preview is published; there is no fallback or partial staging.
        let freshDraft = await historyStore.storage.loadDraft()
        let freshTransfer = await historyStore.storage.inspectTransfer()
        draftState = freshDraft
        transferInspection = freshTransfer
        let freshDraftOccupied: Bool
        switch freshDraft {
        case .saved, .unreadable: freshDraftOccupied = true
        default: freshDraftOccupied = false
        }
        guard generation == stagingGeneration else { return .changed }
        guard canReplaceStaging, stagedBatch == nil, !freshDraftOccupied, !hasUnresolvedTransfer else { return .busy }
        guard topology == BasketSlotTopology.current(defaults: basketStore.defaultsDomain) else { return .changed }
        switch scope {
        case .basket:
            guard basketStore.items == expectedItems else { return .changed }
        case .file(let id, _):
            guard expectedItems.count == 1, expectedItems.first?.id == id,
                  basketStore.items.first(where: { $0.id == id }) == expectedItems.first else { return .changed }
        case .folder(let folderID, _):
            guard ShelfTrayStore.members(inFolder: folderID, from: basketStore.items) == expectedItems,
                  expectedItems.allSatisfy({ $0.folderID == folderID }) else { return .changed }
        }
        guard let currentRecipe = store.recipes.first(where: { $0.id == chosenRecipe.id }),
              currentRecipe == chosenRecipe else { return .recipeChanged }
        showPreview(StagedBatch(approvedRecipe: recipe, inputs: result.inputs, plan: result.plan))
        return .staged(result.plan)
    }


    typealias FileTrayReviewHandoff = BasketReviewHandoff

    /// True when a Clips/Files entry is a file reference rather than copied pixels.
    nonisolated static func isFileTrayBacked(_ item: ClipboardItem) -> Bool {
        (item.type == .files || item.type == .images)
            && item.detail != ClipboardService.copiedImageDetail
            && !item.fileURLs.isEmpty
    }

    /// Exact staged inputs for file-tray entries. Recorded identities are never
    /// refreshed or guessed here: a missing or mismatched identity stays unverified.
    static func fileTrayInputs(from items: [ClipboardItem]) -> [DropRecipeInput] {
        var inputs: [DropRecipeInput] = []
        for item in items {
            let urls = item.fileURLs
            let ids = item.fileIDs
            for (index, url) in urls.enumerated() {
                let identity = ids?.count == urls.count ? ids?[index] : nil
                inputs.append(DropRecipeInput(url: url, capturedIdentity: identity))
            }
        }
        return inputs
    }

    static func exactFileTraySelection(_ expectedItems: [ClipboardItem], in clipboard: ClipboardService) -> Bool {
        guard !expectedItems.isEmpty, Set(expectedItems.map(\.id)).count == expectedItems.count else { return false }
        // One pass over the tray instead of a scan per expected row: at the
        // 500-entry cap the quadratic version stalled the main actor for
        // multiple frames before the preparing state could even appear.
        var byID: [UUID: ClipboardItem] = [:]
        byID.reserveCapacity(clipboard.items.count)
        for item in clipboard.items where byID[item.id] == nil { byID[item.id] = item }
        for expected in expectedItems {
            guard byID[expected.id] == expected else { return false }
        }
        return true
    }

    /// Deliberate handoff of the exact file rows chosen on the notch Files page.
    /// The caller supplies the chosen rows in their review order and the exact
    /// recipe object shown there. Nothing executes or changes the global recipe
    /// selection; the preview opens only after the snapshot is validated again.
    @discardableResult
    func reviewFileTrayItems(
        clipboard: ClipboardService,
        expectedItems: [ClipboardItem],
        recipe chosenRecipe: DropRecipe?
    ) async -> FileTrayReviewHandoff {
        guard canReplaceStaging, stagedBatch == nil else { return .busy }
        await ensureDraftLoaded()
        guard canReplaceStaging, stagedBatch == nil else { return .busy }
        let draftOccupied: Bool
        switch draftState {
        case .saved, .unreadable: draftOccupied = true
        default: draftOccupied = false
        }
        guard !draftOccupied, !hasUnresolvedTransfer else { return .busy }
        guard let chosenRecipe else { return .noRecipe }
        guard let recipe = store.recipes.first(where: { $0.id == chosenRecipe.id }),
              recipe == chosenRecipe else { return .recipeChanged }
        guard Self.exactFileTraySelection(expectedItems, in: clipboard),
              expectedItems.allSatisfy(Self.isFileTrayBacked) else { return .changed }
        let inputs = Self.fileTrayInputs(from: expectedItems)
        guard !inputs.isEmpty else { return .empty }

        let generation = nextStagingGeneration()
        basketReviewWasCancelled = false
        isPreparingBasketReview = true
        let work = Task.detached(priority: .userInitiated) { () -> (inputs: [DropRecipeInput], plan: DropRecipePlan)? in
            let planned = DropRecipePlanner.plan(recipe: recipe, inputs: inputs, verifyInputs: true, classifyInputStates: true)
            return Task.isCancelled ? nil : (inputs, planned)
        }
        basketReviewTask = work
        let result = await work.value
        let wasCancelled = basketReviewWasCancelled
        basketReviewTask = nil
        isPreparingBasketReview = false
        basketReviewWasCancelled = false
        if wasCancelled { return .cancelled }
        guard generation == stagingGeneration, let result else { return .cancelled }

        let freshDraft = await historyStore.storage.loadDraft()
        let freshTransfer = await historyStore.storage.inspectTransfer()
        draftState = freshDraft
        transferInspection = freshTransfer
        let freshDraftOccupied: Bool
        switch freshDraft {
        case .saved, .unreadable: freshDraftOccupied = true
        default: freshDraftOccupied = false
        }
        guard generation == stagingGeneration else { return .changed }
        guard canReplaceStaging, stagedBatch == nil, !freshDraftOccupied, !hasUnresolvedTransfer else { return .busy }
        guard Self.exactFileTraySelection(expectedItems, in: clipboard) else { return .changed }
        guard let currentRecipe = store.recipes.first(where: { $0.id == chosenRecipe.id }),
              currentRecipe == chosenRecipe else { return .recipeChanged }
        showPreview(StagedBatch(approvedRecipe: recipe, inputs: result.inputs, plan: result.plan))
        return .staged(result.plan)
    }

    func cancelReviewPreparation() { cancelBasketReview() }

    func cancelBasketReview() {
        basketReviewWasCancelled = true
        basketReviewTask?.cancel()
        basketReviewTask = nil
        isPreparingBasketReview = false
        nextStagingGeneration()
    }


}

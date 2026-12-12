import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    func chooseInputFiles() {
        guard canReplaceStaging, !isPicking, let recipe = selectedRecipe else { return }
        let generation = nextStagingGeneration()
        isPicking = true
        defer { isPicking = false }
        let urls = pickInputFiles()
        guard generation == stagingGeneration, selectedRecipe == recipe, !urls.isEmpty else { return }
        stageFiles(urls, for: recipe)
    }

    func stageDrop(_ providers: [NSItemProvider]) -> Bool {
        guard canReplaceStaging, !isPicking, let recipe = selectedRecipe else { return false }
        let generation = nextStagingGeneration()
        return providers.loadFileURLs { [weak self] urls in
            guard let self, self.stagingGeneration == generation, self.selectedRecipe == recipe else { return }
            self.stageFiles(urls, for: recipe)
        }
    }

    func stageFiles(_ urls: [URL], for explicitRecipe: DropRecipe? = nil) {
        guard canReplaceStaging else { return }
        guard let recipe = explicitRecipe ?? selectedRecipe else { return }
        let inputs = DropRecipeInput.stage(urls)
        guard !inputs.isEmpty else { return }
        let planned = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        showPreview(StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: planned))
    }

    @discardableResult
    func nextStagingGeneration() -> UUID {
        stagingGeneration = UUID()
        basketReviewTask?.cancel()
        basketReviewTask = nil
        isPreparingBasketReview = false
        if isReviewingPart {
            partReviewTask?.cancel()
            partReviewTask = nil
            isReviewingPart = false
        }
        return stagingGeneration
    }

    func showPreview(_ batch: StagedBatch) {
        nextStagingGeneration()
        pendingPart = nil
        stagedBatch = batch
        actionNotice = nil
        phase = .idle
    }

    func ensureDraftLoaded() async {
        guard draftState == nil || transferInspection == nil else { return }
        if let draftLoadTask {
            await draftLoadTask.value
            return
        }
        let task = Task { @MainActor in
            self.isChangingDraft = true
            let draft = await self.historyStore.storage.loadDraft()
            let transfer = await self.historyStore.storage.inspectTransfer()
            self.draftState = draft
            self.transferInspection = transfer
            self.isChangingDraft = false
        }
        draftLoadTask = task
        await task.value
        draftLoadTask = nil
    }

    /// Whether this fresh, non-multipart preview can be explicitly persisted
    /// as one reviewed selection in the existing local draft store.
    func stagedDraftSaveBlocker(for batch: StagedBatch) -> StagedDraftSaveBlocker? {
        guard !phase.isRunning, activeTask == nil, !isChangingDraft, !isReviewingPart, !isPicking,
              pendingPart == nil, !hasUnresolvedTransfer else { return .busy }
        switch draftState {
        case .saved, .unreadable: return .busy
        case .absent, .none: break
        }
        guard !batch.origin.usesDurableHandoff else { return .durableHandoff }
        guard batch.plan.part == nil, batch.plan.readyOverflowCount == 0 else { return .multipartPreview }
        guard batch.inputs.count <= DropRecipeHistoryStore.maxReportsPerBatch else { return .tooLarge }
        guard batch.plan.validationIssues.isEmpty,
              let destinationIdentity = batch.plan.destinationIdentity,
              FileIdentity.isStable(destinationIdentity) else { return .invalidRecipeOrDestination }
        let unverified = batch.inputs.filter { input in
            guard let identity = input.capturedIdentity else { return true }
            return !FileIdentity.isStable(identity)
        }.count
        guard unverified == 0 else { return .unverifiedIdentity(count: unverified) }
        return nil
    }

    static func stagedDraftSaveBlockerMessage(_ blocker: StagedDraftSaveBlocker) -> String {
        switch blocker {
        case .busy:
            L10n.s("Finish the current recipe work before saving this selection.")
        case .durableHandoff:
            L10n.s("This preview is already backed by a saved draft or interrupted-part record.")
        case .multipartPreview:
            L10n.s("Review and run a part first; its remaining files can then be saved.")
        case .tooLarge:
            L10n.f("Saving a reviewed selection is limited to %lld files. Review a part instead.", DropRecipeHistoryStore.maxReportsPerBatch)
        case .invalidRecipeOrDestination:
            L10n.s("Fix the recipe or destination before saving this selection.")
        case .unverifiedIdentity(let count):
            L10n.f("%lld files don’t have a verifiable identity, so this selection can’t be saved safely.", count)
        }
    }

    /// Explicitly saves the exact currently reviewed fresh selection. The draft
    /// stores every staged row in order — including rows currently skipped for
    /// a precise reason — using the immutable recipe/destination snapshot. On
    /// success the volatile preview closes so the durable draft card is the
    /// single continuation path; nothing runs or is reauthorized.
    @discardableResult
    func saveStagedBatchAsDraft(reviewing id: UUID) async -> StagedDraftSaveOutcome {
        guard let batch = stagedBatch, batch.id == id else { return .blocked(.busy) }
        await ensureDraftLoaded()
        guard stagedBatch == batch else { return .blocked(.busy) }
        if let blocker = stagedDraftSaveBlocker(for: batch) {
            actionNotice = ActionNotice(kind: .warning, message: Self.stagedDraftSaveBlockerMessage(blocker))
            return .blocked(blocker)
        }
        isChangingDraft = true
        defer { isChangingDraft = false }
        do {
            // Use the full row count as the part limit rather than the number
            // currently ready: an inaccessible file that later becomes readable
            // is still part of the exact saved selection and must reappear.
            let draft = try await historyStore.storage.saveDraft(
                recipe: batch.approvedRecipe,
                destinationIdentity: batch.plan.destinationIdentity,
                inputs: batch.inputs,
                limit: batch.inputs.count,
                purpose: .stagedSelection,
                replacing: nil
            )
            guard stagedBatch == batch else {
                // The write is valid durable state; do not hide it because the
                // volatile preview changed concurrently.
                draftState = .saved(draft)
                return .saved(draft)
            }
            draftState = .saved(draft)
            nextStagingGeneration()
            stagedBatch = nil
            actionNotice = ActionNotice(kind: .info, message: L10n.s("Reviewed selection saved. Open the saved draft to review it again; nothing runs automatically."))
            return .saved(draft)
        } catch {
            await reportDraftError(error)
            return .failed
        }
    }

    func saveRemainingDraft(after id: UUID) async {
        guard phase.finishedSummary?.id == id, let pendingPart, canSaveRemainingDraft else { return }
        isChangingDraft = true
        defer { isChangingDraft = false }
        do {
            let draft = try await historyStore.storage.saveDraft(recipe: pendingPart.recipe,
                destinationIdentity: pendingPart.destinationIdentity, inputs: pendingPart.inputs, limit: pendingPart.limit,
                jobID: pendingPart.jobID, jobPartIndex: pendingPart.jobPartIndex, replacing: pendingPart.draft)
            draftState = .saved(draft)
            self.pendingPart = PendingPart(recipe: pendingPart.recipe, destinationIdentity: pendingPart.destinationIdentity,
                                           inputs: pendingPart.inputs, limit: pendingPart.limit, draft: draft,
                                           jobID: pendingPart.jobID, jobPartIndex: pendingPart.jobPartIndex)
            actionNotice = nil
        } catch {
            await reportDraftError(error)
        }
    }

    func discardDraft(expected: DropRecipeHistoryStorage.DraftState) async {
        guard canDiscardDraft, draftState == expected else { return }
        isChangingDraft = true
        defer { isChangingDraft = false }
        do {
            try await historyStore.storage.discardDraft(expected: expected)
            draftState = .absent
            if let pendingPart {
                self.pendingPart = PendingPart(recipe: pendingPart.recipe, destinationIdentity: pendingPart.destinationIdentity,
                                               inputs: pendingPart.inputs, limit: pendingPart.limit, draft: nil,
                                               jobID: pendingPart.jobID, jobPartIndex: pendingPart.jobPartIndex)
            }
            actionNotice = nil
        } catch {
            await reportDraftError(error)
        }
    }

    func reportDraftError(_ error: Error) async {
        draftState = await historyStore.storage.loadDraft()
        transferInspection = await historyStore.storage.inspectTransfer()
        actionNotice = ActionNotice(kind: .warning, message: L10n.s((error as? DropRecipeDraftError ?? .write).messageKey))
    }

    func openDraft(_ draft: DropRecipeDraft) async {
        guard canOpenDraft, draftState == .saved(draft), let recipe = draft.recipe, let limit = draft.limit else { return }
        let generation = nextStagingGeneration()
        isChangingDraft = true
        let current = await historyStore.storage.loadDraft()
        draftState = current
        isChangingDraft = false
        guard generation == stagingGeneration else { return }
        guard current == .saved(draft) else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s(DropRecipeDraftError.stale.messageKey))
            return
        }
        await replacePartPreview(recipe: recipe, inputs: draft.sources.map(\.input), expected: draft.destinationIdentity,
                                 limit: limit, origin: .savedDraft(draft), jobID: draft.jobID,
                                 jobPartIndex: draft.jobPartIndex, classifyInputStates: true)?.value
    }

    func openTransfer(_ transfer: DropRecipePartTransfer) async {
        guard canOpenTransfer, case .some(.reviewable(let current, _)) = transferInspection, current == transfer,
              let recipe = transfer.recipe, let limit = transfer.limit else { return }
        let generation = nextStagingGeneration()
        isChangingDraft = true
        let inspected = await historyStore.storage.inspectTransfer()
        transferInspection = inspected
        isChangingDraft = false
        guard generation == stagingGeneration else { return }
        guard case .reviewable(let verified, _) = inspected, verified == transfer else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s(DropRecipeDraftError.stale.messageKey))
            return
        }
        await replacePartPreview(recipe: recipe, inputs: transfer.inputs, expected: transfer.destinationIdentity,
                                 limit: limit, origin: .interruptedTransfer(transfer), jobID: transfer.jobID,
                                 jobPartIndex: transfer.jobPartIndex, classifyInputStates: true)?.value
    }

    func discardTransfer(expected: DropRecipeHistoryStorage.TransferInspection) async {
        guard canDiscardTransfer, transferInspection == expected else { return }
        isChangingDraft = true
        defer { isChangingDraft = false }
        do {
            try await historyStore.storage.discardTransfer(expected: expected)
            transferInspection = await historyStore.storage.inspectTransfer()
            actionNotice = nil
        } catch {
            await reportDraftError(error)
        }
    }

    /// A durable saved remainder proven to belong to one multipart job. The
    /// record is resolved only through persisted jobID linkage — never inferred
    /// from names, timing, or archive order, and never across jobs.

}

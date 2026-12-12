import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Single app-owned workflow controller for Drop Recipes shared across Settings
/// and the everyday menu-bar runner. Closing any view never cancels or
/// duplicates an active job, and Settings edits or recipe selection changes
/// never silently replace an already staged or in-flight batch.
@MainActor
final class DropRecipeSession: ObservableObject {
    static let shared = DropRecipeSession(store: .shared, historyStore: .shared)

    struct RetryContext: Equatable {
        let sourceBatchID: UUID
        let sourceRecipeName: String
        let excludedMissingCount: Int
        let excludedReplacedCount: Int
        let excludedUnverifiableCount: Int
        let excludedNames: [String]

        var totalExcluded: Int {
            excludedMissingCount + excludedReplacedCount + excludedUnverifiableCount
        }
    }

    struct RemainderContext: Equatable {
        let sourceBatchID: UUID
        let sourceRecipeName: String
        let excludedMissingCount: Int
        let excludedReplacedCount: Int
        let excludedUnverifiableCount: Int
        let excludedNames: [String]
        let unconfirmedNames: [String]

        var totalExcludedSources: Int {
            excludedMissingCount + excludedReplacedCount + excludedUnverifiableCount
        }
        var unconfirmedCount: Int { unconfirmedNames.count }
    }

    enum StagedOrigin: Equatable {
        case fresh
        case retryFailed(RetryContext)
        case runRemaining(RemainderContext)
        case savedDraft(DropRecipeDraft)
        case interruptedTransfer(DropRecipePartTransfer)

        var draft: DropRecipeDraft? {
            if case .savedDraft(let draft) = self { return draft }
            return nil
        }

        var transfer: DropRecipePartTransfer? {
            if case .interruptedTransfer(let transfer) = self { return transfer }
            return nil
        }

        var usesDurableHandoff: Bool { draft != nil || transfer != nil }
    }

    struct StagedBatch: Equatable {
        let id = UUID()
        /// Exact recipe snapshot the user staged and previewed files against.
        let approvedRecipe: DropRecipe
        let inputs: [DropRecipeInput]
        let plan: DropRecipePlan
        let origin: StagedOrigin
        /// Approved multipart job root carried into the next part's durable
        /// record; nil for standalone staging and recovery replays.
        let jobID: UUID?
        /// Approved position of this part within the job, carried through the
        /// same durable handoff so archived parts keep approval order.
        let jobPartIndex: Int?

        var retryContext: RetryContext? {
            if case .retryFailed(let ctx) = origin { return ctx }
            return nil
        }

        var remainderContext: RemainderContext? {
            if case .runRemaining(let ctx) = origin { return ctx }
            return nil
        }

        init(
            approvedRecipe: DropRecipe,
            inputs: [DropRecipeInput],
            plan: DropRecipePlan,
            origin: StagedOrigin = .fresh,
            jobID: UUID? = nil,
            jobPartIndex: Int? = nil
        ) {
            self.approvedRecipe = approvedRecipe
            self.inputs = inputs
            self.plan = plan
            self.origin = origin
            self.jobID = jobID
            self.jobPartIndex = jobPartIndex
        }

        init(
            approvedRecipe: DropRecipe,
            inputs: [DropRecipeInput],
            plan: DropRecipePlan,
            retryContext: RetryContext?
        ) {
            self.approvedRecipe = approvedRecipe
            self.inputs = inputs
            self.plan = plan
            self.origin = retryContext.map { .retryFailed($0) } ?? .fresh
            self.jobID = nil
            self.jobPartIndex = nil
        }
    }

    private struct PendingPart {
        let recipe: DropRecipe
        let destinationIdentity: String?
        let inputs: [DropRecipeInput]
        let limit: Int
        let draft: DropRecipeDraft?
        /// Archive id of the first batch of the approved multipart job this
        /// remainder continues; propagated to every later approved part.
        let jobID: UUID
        /// Approved position of the next part within that job; nil when the
        /// just-finished part predates index persistence, keeping the chain
        /// honestly unordered instead of guessed.
        let jobPartIndex: Int?
    }

    enum StagedDrift: Equatable {
        case settingsEdited(updated: DropRecipe)
        case selectionChanged(selected: DropRecipe)
        case recipeDeleted(replacement: DropRecipe?)
    }

    struct ActiveJob: Equatable, Sendable {
        let id: UUID
        let recipe: DropRecipe
        let progress: DropRecipeRunProgress
    }

    enum Phase: Equatable {
        case idle
        case running(ActiveJob)
        case finished(DropRecipeSummary)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var activeJob: ActiveJob? {
            if case .running(let job) = self { return job }
            return nil
        }

        var finishedSummary: DropRecipeSummary? {
            if case .finished(let summary) = self { return summary }
            return nil
        }
    }

    struct ActionNotice: Equatable {
        enum Kind: Equatable {
            case warning
            case info
        }
        let kind: Kind
        let message: String
    }

    enum RetryPreparationOutcome: Equatable {
        case busy
        case noFailedItems
        case noneEligible(DropRecipeHistoryVerification.FailedRetryInspection)
        case staged(DropRecipePlan, DropRecipeHistoryVerification.FailedRetryInspection)
    }

    enum RemainderPreparationOutcome: Equatable {
        case busy
        case notInterrupted
        case noRemainingItems(DropRecipeHistoryVerification.RemainderInspection)
        case noneEligible(DropRecipeHistoryVerification.RemainderInspection)
        case invalidDestination(DropRecipeHistoryVerification.RemainderInspection)
        case staged(DropRecipePlan, DropRecipeHistoryVerification.RemainderInspection)
    }

    enum StagedDraftSaveBlocker: Equatable {
        case busy
        case durableHandoff
        case multipartPreview
        case tooLarge
        case invalidRecipeOrDestination
        case unverifiedIdentity(count: Int)
    }

    enum StagedDraftSaveOutcome: Equatable {
        case saved(DropRecipeDraft)
        case blocked(StagedDraftSaveBlocker)
        case failed
    }

    enum BasketReviewScope: Equatable, Sendable {
        case basket
        case file(UUID, name: String)
        case folder(id: String, name: String)
    }

    enum BasketReviewHandoff: Equatable {
        case staged(DropRecipePlan)
        case busy
        case empty
        case changed
        case noRecipe
        case recipeChanged
        case cancelled
    }

    /// Pure in-memory summary read by `MenuBarPopupView` on open (zero disk I/O).
    enum MenuStatus: Equatable {
        case running(recipeName: String, completed: Int, total: Int)
        case finished(recipeName: String, succeeded: Int, failed: Int, cancelled: Bool)
        case stopped(recipeName: String, notAttempted: Int)
        case staged(recipeName: String, count: Int)
        case idle(recipeCount: Int, selectedName: String?, needsDestination: Bool)
    }

    let store: DropRecipeStore
    let historyStore: DropRecipeHistoryStore
    @Published private(set) var stagedBatch: StagedBatch?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var startedJobCount: Int = 0
    @Published private(set) var actionNotice: ActionNotice?
    @Published private(set) var isReviewingPart = false
    @Published private(set) var draftState: DropRecipeHistoryStorage.DraftState?
    @Published private(set) var transferInspection: DropRecipeHistoryStorage.TransferInspection?
    @Published private(set) var isChangingDraft = false
    @Published private(set) var isPreparingBasketReview = false
    @Published private var pendingPart: PendingPart?

    var pickDestination: @MainActor (URL?) -> URL?
    var pickInputFiles: @MainActor () -> [URL]
    var revealOutputs: @MainActor ([URL]) -> Void

    private var activeTask: Task<Void, Never>?
    private var partReviewTask: Task<Void, Never>?
    private var draftLoadTask: Task<Void, Never>?
    private var basketReviewTask: Task<(inputs: [DropRecipeInput], plan: DropRecipePlan)?, Never>?
    private var basketReviewWasCancelled = false
    private var stagingGeneration = UUID()
    private var isPicking = false

    init(
        store: DropRecipeStore? = nil,
        historyStore: DropRecipeHistoryStore? = nil,
        pickDestination: @escaping @MainActor (URL?) -> URL? = DropRecipeSession.defaultPickDestination,
        pickInputFiles: @escaping @MainActor () -> [URL] = DropRecipeSession.defaultPickInputFiles,
        revealOutputs: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    ) {
        self.store = store ?? .shared
        self.historyStore = historyStore ?? .shared
        self.pickDestination = pickDestination
        self.pickInputFiles = pickInputFiles
        self.revealOutputs = revealOutputs
    }

    deinit {
        activeTask?.cancel()
        partReviewTask?.cancel()
        basketReviewTask?.cancel()
    }

    var selectedRecipe: DropRecipe? { store.selectedRecipe }
    var stagedInputs: [DropRecipeInput] { stagedBatch?.inputs ?? [] }
    var plan: DropRecipePlan? { stagedBatch?.plan }
    var pendingPartCount: Int { pendingPart?.inputs.count ?? 0 }
    var hasUnresolvedTransfer: Bool {
        switch transferInspection {
        case .some(.reviewable(_, _)), .some(.unreadable), .some(.unverifiable(_, _)): return true
        default: return false
        }
    }
    var canOpenDraft: Bool {
        !phase.isRunning && stagedBatch == nil && pendingPart == nil && !isChangingDraft && !isReviewingPart && !isPicking
            && !hasUnresolvedTransfer
    }
    var canOpenTransfer: Bool {
        !phase.isRunning && stagedBatch == nil && pendingPart == nil && !isChangingDraft && !isReviewingPart && !isPicking
    }
    var canDiscardTransfer: Bool {
        !phase.isRunning && !isReviewingPart && !isChangingDraft && !isPicking && stagedBatch?.origin.transfer == nil
    }
    var canDiscardDraft: Bool {
        !phase.isRunning && !isReviewingPart && !isChangingDraft && !isPicking && stagedBatch?.origin.draft == nil
    }
    var canSaveRemainingDraft: Bool {
        guard let pendingPart, let summary = phase.finishedSummary, historyStore.runError == nil,
              summary.unconfirmedCount == 0, summary.failedCount == 0,
              !isChangingDraft, !isReviewingPart, !isPicking else { return false }
        switch draftState {
        case nil, .some(.absent): return true
        case .saved(let draft): return pendingPart.draft == draft && !isPendingPartSaved
        case .unreadable: return false
        }
    }
    var isPendingPartSaved: Bool {
        guard let pendingPart, case .saved(let draft) = draftState else { return false }
        return pendingPart.draft == draft && draft.recipe == pendingPart.recipe
            && draft.destinationIdentity == pendingPart.destinationIdentity
            && draft.sources.map(\.id) == pendingPart.inputs.map(\.id)
    }
    var hasPartPreview: Bool {
        guard let plan else { return false }
        return plan.part != nil || plan.readyOverflowCount > 0
    }
    private var canReplaceStaging: Bool {
        !phase.isRunning && activeTask == nil && !hasPartPreview && pendingPart == nil && !isChangingDraft && !isPreparingBasketReview
    }

    /// Detects whether the user edited settings, switched recipes, or deleted
    /// the recipe after staging a batch, without silently mutating the preview.
    var stagedDrift: StagedDrift? {
        guard let batch = stagedBatch else { return nil }
        let approved = batch.approvedRecipe
        guard let latest = store.recipes.first(where: { $0.id == approved.id }) else {
            return .recipeDeleted(replacement: store.selectedRecipe)
        }
        if let selected = store.selectedRecipe, selected.id != approved.id {
            return .selectionChanged(selected: selected)
        }
        if latest != approved {
            return .settingsEdited(updated: latest)
        }
        return nil
    }

    /// True when a running job's approved snapshot differs from the current
    /// editor selection or edited recipe settings.
    var activeJobDiffersFromSelection: Bool {
        guard case .running(let job) = phase else { return false }
        return store.selectedRecipe != job.recipe
    }

    /// Pure in-memory status for the menu-bar popup row (never touches disk).
    var menuStatus: MenuStatus {
        switch phase {
        case .running(let job):
            return .running(
                recipeName: job.recipe.name,
                completed: job.progress.completed,
                total: job.progress.total
            )
        case .finished(let summary):
            if let pendingPart {
                return .staged(recipeName: pendingPart.recipe.name, count: pendingPart.inputs.count)
            }
            if summary.notAttemptedCount > 0 || summary.unconfirmedCount > 0 {
                return .stopped(recipeName: summary.recipeName, notAttempted: summary.notAttemptedCount)
            }
            return .finished(
                recipeName: summary.recipeName,
                succeeded: summary.succeededCount,
                failed: summary.failedCount,
                cancelled: summary.wasCancelled
            )
        case .idle:
            if let batch = stagedBatch {
                return .staged(recipeName: batch.approvedRecipe.name, count: batch.inputs.count)
            }
            let selected = store.selectedRecipe
            return .idle(
                recipeCount: store.recipes.count,
                selectedName: selected?.name,
                needsDestination: selected.map { !$0.hasDestinationPath } ?? true
            )
        }
    }

    func dismissNotice() {
        actionNotice = nil
    }

    // MARK: - Recipe selection & Settings edits (never silently alter staged/running jobs)

    func selectRecipe(_ id: UUID?) {
        nextStagingGeneration()
        store.select(id)
    }

    @discardableResult
    func createRecipe() -> DropRecipe {
        nextStagingGeneration()
        let count = store.recipes.count + 1
        let name = count == 1 ? L10n.s("Web Screenshots") : L10n.f("Recipe %lld", count)
        return store.create(name: name)
    }

    func updateSelected(_ mutate: (inout DropRecipe) -> Void) {
        guard var recipe = selectedRecipe else { return }
        mutate(&recipe)
        nextStagingGeneration()
        store.update(recipe)
    }

    func renameSelected(to newName: String) {
        guard let recipe = selectedRecipe else { return }
        nextStagingGeneration()
        store.rename(id: recipe.id, to: newName)
    }

    func deleteSelected() {
        guard let recipe = selectedRecipe else { return }
        nextStagingGeneration()
        store.delete(id: recipe.id)
    }

    func chooseDestination() {
        guard !isPicking, let recipe = selectedRecipe else { return }
        let generation = nextStagingGeneration()
        isPicking = true
        defer { isPicking = false }
        guard let chosen = pickDestination(recipe.destinationURL), generation == stagingGeneration,
              selectedRecipe == recipe else { return }
        updateSelected { $0.destinationPath = chosen.standardizedFileURL.path }
    }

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

    private static func exactFileTraySelection(_ expectedItems: [ClipboardItem], in clipboard: ClipboardService) -> Bool {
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
    private func nextStagingGeneration() -> UUID {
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

    private func showPreview(_ batch: StagedBatch) {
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

    private func reportDraftError(_ error: Error) async {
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
    enum JobRemainderRecord: Equatable, Sendable {
        case draft(DropRecipeDraft)
        case transfer(DropRecipePartTransfer, overlapsDraft: Bool)

        /// Files the handoff would stage, in saved order.
        var pendingCount: Int {
            switch self {
            case .draft(let draft): return draft.sources.count
            case .transfer(let transfer, _): return transfer.sources.count
            }
        }

        var recipe: DropRecipe? {
            switch self {
            case .draft(let draft): return draft.recipe
            case .transfer(let transfer, _): return transfer.recipe
            }
        }
    }

    struct JobRemainderHandoff: Equatable, Sendable {
        enum Unavailable: Equatable, Sendable {
            /// Durable draft/transfer state has not finished loading.
            case checking
            /// No saved remainder exists at all.
            case none
            /// A remainder exists but cannot be proven for this job: unreadable,
            /// unverifiable, or saved before job linkage existed.
            case unproven
            /// A remainder exists and persisted jobID proves it belongs to a
            /// different job.
            case otherJob
        }

        /// Proven records for the queried job root, saved draft first.
        var records: [JobRemainderRecord]
        /// Why no handoff is offered; nil while proven records exist.
        var unavailable: Unavailable?
    }

    /// Resolves the saved remainder proven to belong to the multipart job
    /// rooted at `rootID`. Only a durable draft or an explicitly recoverable
    /// transfer whose recorded root matches qualifies. Unreadable,
    /// unverifiable, unlinked, already-recorded, or other-job records are
    /// reported honestly — never substituted and never reconstructed.
    func jobRemainderHandoff(rootID: UUID) -> JobRemainderHandoff {
        guard let draftState, let transferInspection else {
            return JobRemainderHandoff(records: [], unavailable: .checking)
        }
        var records: [JobRemainderRecord] = []
        var sawUnproven = false
        var sawOtherJob = false
        switch draftState {
        case .saved(let draft):
            if draft.purpose == .stagedSelection {
                break
            } else if draft.jobID == rootID {
                records.append(.draft(draft))
            } else if draft.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .unreadable:
            sawUnproven = true
        case .absent:
            break
        }
        switch transferInspection {
        case .reviewable(let transfer, let overlapsDraft):
            if transfer.jobID == rootID {
                records.append(.transfer(transfer, overlapsDraft: overlapsDraft))
            } else if transfer.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .owned(let transfer, _):
            // The part already reached the journal or archive — there is no
            // remainder left to hand off, but its provenance still explains
            // why nothing is offered.
            if transfer.jobID == rootID {
                break
            } else if transfer.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .unreadable, .unverifiable:
            sawUnproven = true
        case .absent:
            break
        }
        guard records.isEmpty else {
            return JobRemainderHandoff(records: records, unavailable: nil)
        }
        if sawUnproven {
            return JobRemainderHandoff(records: [], unavailable: .unproven)
        }
        if sawOtherJob {
            return JobRemainderHandoff(records: [], unavailable: .otherJob)
        }
        return JobRemainderHandoff(records: [], unavailable: JobRemainderHandoff.Unavailable.none)
    }

    /// The saved-remainder handoff offered straight from a Recent batch card.
    /// Fires only for the gap case: the batch has no proven job members — a
    /// lone root awaiting its first continuation — and a durable draft or
    /// recoverable transfer proves membership through persisted jobID alone.
    /// Returns nil whenever a job-results scope already covers the batch or
    /// no proven remainder exists, so arbitrary lone roots never become jobs.
    func recentRemainderHandoff(for batch: DropRecipeBatchRecord,
                                in batches: [DropRecipeBatchRecord]) -> JobRemainderHandoff? {
        guard DropRecipeJobReceipt.members(for: batch, in: batches) == nil else { return nil }
        let handoff = jobRemainderHandoff(rootID: batch.jobID ?? batch.id)
        return handoff.records.isEmpty ? nil : handoff
    }

    @discardableResult
    func previewPart(limit: Int, reviewing id: UUID) -> Task<Void, Never>? {
        guard !phase.isRunning, let batch = stagedBatch, batch.id == id, hasPartPreview,
              (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(limit) else { return nil }
        return replacePartPreview(recipe: batch.approvedRecipe, inputs: batch.inputs, expected: batch.plan.destinationIdentity,
                                  limit: limit, origin: batch.origin, jobID: batch.jobID,
                                  jobPartIndex: batch.jobPartIndex)
    }

    @discardableResult
    func previewNextPart(after id: UUID) -> Task<Void, Never>? {
        guard activeTask == nil, !isChangingDraft, phase.finishedSummary?.id == id, let pendingPart else { return nil }
        return replacePartPreview(recipe: pendingPart.recipe, inputs: pendingPart.inputs, expected: pendingPart.destinationIdentity,
                                  limit: pendingPart.limit,
                                  origin: pendingPart.draft.map(StagedOrigin.savedDraft) ?? .fresh,
                                  jobID: pendingPart.jobID, jobPartIndex: pendingPart.jobPartIndex)
    }

    @discardableResult
    func choosePartDestination(reviewing id: UUID) -> Task<Void, Never>? {
        guard !phase.isRunning, !isPicking, !isReviewingPart, !isChangingDraft, let batch = stagedBatch, batch.id == id,
              let part = batch.plan.part else { return nil }
        let generation = nextStagingGeneration()
        isPicking = true
        defer { isPicking = false }
        guard let destination = pickDestination(batch.approvedRecipe.destinationURL),
              generation == stagingGeneration, stagedBatch?.id == id else { return nil }
        var recipe = batch.approvedRecipe
        recipe.destinationPath = destination.standardizedFileURL.path
        return replacePartPreview(recipe: recipe, inputs: batch.inputs, expected: nil, limit: part.limit,
                                  origin: batch.origin, jobID: batch.jobID, jobPartIndex: batch.jobPartIndex)
    }

    private func replacePartPreview(recipe: DropRecipe, inputs: [DropRecipeInput], expected: String?,
                                    limit: Int, origin: StagedOrigin, jobID: UUID? = nil,
                                    jobPartIndex: Int? = nil, classifyInputStates: Bool = false) -> Task<Void, Never>? {
        planPart(recipe: recipe, inputs: inputs, expected: expected, limit: limit, classifyInputStates: classifyInputStates) { [weak self] plan in
            self?.showPreview(StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: plan, origin: origin,
                                          jobID: jobID, jobPartIndex: jobPartIndex))
            return nil
        }
    }

    private func planPart(recipe: DropRecipe, inputs: [DropRecipeInput], expected: String?, limit: Int,
                          classifyInputStates: Bool = false,
                          apply: @escaping @MainActor (DropRecipePlan) -> Task<Void, Never>?) -> Task<Void, Never>? {
        guard !isReviewingPart else { return nil }
        let generation = nextStagingGeneration()
        isReviewingPart = true
        let task = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                DropRecipePlanner.plan(recipe: recipe, inputs: inputs, expectedDestinationIdentity: expected, partLimit: limit, classifyInputStates: classifyInputStates)
            }
            let plan = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, generation == self.stagingGeneration else { return }
            self.partReviewTask = nil
            self.isReviewingPart = false
            guard !Task.isCancelled else { return }
            if let execution = apply(plan) { await execution.value }
        }
        partReviewTask = task
        return task
    }

    private func scopedBatch(_ batch: DropRecipeBatchRecord, reportID: UUID?) -> DropRecipeBatchRecord {
        guard let reportID else { return batch }
        return DropRecipeBatchRecord(
            id: batch.id,
            finishedAt: batch.finishedAt,
            recipe: batch.recipe,
            reports: batch.reports.filter { $0.id == reportID },
            wasCancelled: batch.wasCancelled,
            completionState: batch.completionState,
            destinationIdentity: batch.destinationIdentity,
            inputCount: batch.inputCount,
            summarizedSkips: batch.summarizedSkips,
            unapprovedReadyCount: batch.unapprovedReadyCount,
            jobID: batch.jobID,
            jobPartIndex: batch.jobPartIndex
        )
    }

    private func canStageHistory() -> Bool {
        guard !phase.isRunning, activeTask == nil, !isChangingDraft, !isReviewingPart else { return false }
        guard draftState != nil, transferInspection != nil else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Interrupted-part recovery is still being checked. Try again in a moment."))
            return false
        }
        guard !hasUnresolvedTransfer, draftState != .unreadable else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Resolve the interrupted saved part before previewing a batch from Recent."))
            return false
        }
        if hasPartPreview || pendingPart != nil {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Finish or clear the staged parts before previewing a batch from Recent."))
            return false
        }
        return true
    }

    /// Explicitly previews ONLY eligible `.failed` files from a past batch
    /// using that batch's immutable recipe snapshot and destination. Never
    /// auto-runs, never retries succeeded/skipped/cancelled items, and never
    /// silently rebinds missing or replaced same-path impostors.
    @discardableResult
    func prepareRetryFailed(for batch: DropRecipeBatchRecord, reportID: UUID? = nil) -> RetryPreparationOutcome {
        guard canStageHistory() else { return .busy }
        let batch = scopedBatch(batch, reportID: reportID)
        let inspection = DropRecipeHistoryVerification.inspectFailedRetry(for: batch)
        guard inspection.totalFailedCount > 0 else {
            return .noFailedItems
        }
        guard !inspection.eligibleInputs.isEmpty else {
            let message: String
            if inspection.replacedCount > 0 && inspection.missingCount == 0 {
                message = L10n.s("Failed files were replaced at their paths and won’t be retried automatically. Restage the files you want to run.")
            } else if inspection.missingCount > 0 && inspection.replacedCount == 0 {
                message = L10n.s("Failed files are no longer at their original paths. Restage them manually to run again.")
            } else {
                message = L10n.s("Original failed files couldn’t be confirmed (missing or replaced). Restage them manually to run again.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
            return .noneEligible(inspection)
        }

        let planned = DropRecipePlanner.plan(recipe: batch.recipe, inputs: inspection.eligibleInputs,
                                             expectedDestinationIdentity: batch.destinationIdentity)
        let context = RetryContext(
            sourceBatchID: batch.id,
            sourceRecipeName: batch.recipe.name,
            excludedMissingCount: inspection.missingCount,
            excludedReplacedCount: inspection.replacedCount,
            excludedUnverifiableCount: inspection.unverifiableCount,
            excludedNames: inspection.excluded.map(\.sourceName)
        )
        showPreview(StagedBatch(
            approvedRecipe: batch.recipe,
            inputs: inspection.eligibleInputs,
            plan: planned,
            origin: .retryFailed(context)
        ))
        return .staged(planned, inspection)
    }

    /// Explicitly previews ONLY verified `.notAttempted` files from an
    /// `.interrupted` batch using that batch's immutable recipe snapshot and
    /// explicit destination. `.unconfirmed` files (stopped mid-file / after
    /// publish before receipt) are always excluded, missing/replaced sources
    /// are never silently rebound, and moved/missing destinations are refused
    /// rather than silently relinked.
    @discardableResult
    func prepareRunRemaining(for batch: DropRecipeBatchRecord, reportID: UUID? = nil) -> RemainderPreparationOutcome {
        guard canStageHistory() else { return .busy }
        let batch = scopedBatch(batch, reportID: reportID)
        guard batch.isInterrupted else { return .notInterrupted }

        let inspection = DropRecipeHistoryVerification.inspectRemainder(for: batch)
        guard inspection.totalNotAttemptedCount > 0 else {
            if inspection.unconfirmedCount > 0 {
                actionNotice = ActionNotice(
                    kind: .warning,
                    message: L10n.s("No unattempted files remain. Check the destination folder for any unconfirmed files and restage manually if needed.")
                )
            }
            return .noRemainingItems(inspection)
        }
        guard inspection.destinationIssues.isEmpty else {
            let reason = inspection.destinationIssues.first?.message
                ?? L10n.s("The destination folder no longer exists or is not a folder.")
            actionNotice = ActionNotice(kind: .warning, message: reason)
            return .invalidDestination(inspection)
        }
        guard !inspection.eligibleInputs.isEmpty else {
            let message: String
            if inspection.replacedCount > 0 && inspection.missingCount == 0 {
                message = L10n.s("Remaining files were replaced at their paths and won’t be run automatically. Restage the files you want to run.")
            } else if inspection.missingCount > 0 && inspection.replacedCount == 0 {
                message = L10n.s("Remaining files are no longer at their original paths. Restage them manually to run again.")
            } else {
                message = L10n.s("Remaining files couldn’t be confirmed as the originals (missing or replaced). Restage them manually to run again.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
            return .noneEligible(inspection)
        }

        let planned = DropRecipePlanner.plan(recipe: batch.recipe, inputs: inspection.eligibleInputs,
                                             expectedDestinationIdentity: batch.destinationIdentity)
        let context = RemainderContext(
            sourceBatchID: batch.id,
            sourceRecipeName: batch.recipe.name,
            excludedMissingCount: inspection.missingCount,
            excludedReplacedCount: inspection.replacedCount,
            excludedUnverifiableCount: inspection.unverifiableCount,
            excludedNames: inspection.excludedNotAttempted.map(\.sourceName),
            unconfirmedNames: inspection.unconfirmedNames
        )
        // A later run cannot edit the interrupted receipt, so the explicitly
        // approved remainder is a continuation of that exact job. Roots are
        // implicitly part 1; pre-index continuations stay honestly unordered.
        let finishedIndex = batch.jobPartIndex ?? (batch.jobID == nil ? 1 : nil)
        showPreview(StagedBatch(
            approvedRecipe: batch.recipe,
            inputs: inspection.eligibleInputs,
            plan: planned,
            origin: .runRemaining(context),
            jobID: batch.jobID ?? batch.id,
            jobPartIndex: finishedIndex.map { $0 + 1 }
        ))
        return .staged(planned, inspection)
    }

    /// Explicit opt-in action to re-plan the staged inputs against the currently
    /// selected/updated recipe after Settings edits or recipe selection changes.
    func applySelectedRecipeToStagedBatch(reviewing id: UUID? = nil) {
        guard !phase.isRunning, let batch = stagedBatch, id == nil || id == batch.id, let target = selectedRecipe else { return }
        let expected = target.destinationPath == batch.approvedRecipe.destinationPath ? batch.plan.destinationIdentity : nil
        if let part = batch.plan.part {
            _ = replacePartPreview(recipe: target, inputs: batch.inputs, expected: expected, limit: part.limit,
                                   origin: batch.origin, jobID: batch.jobID, jobPartIndex: batch.jobPartIndex)
            return
        }
        let planned = DropRecipePlanner.plan(recipe: target, inputs: batch.inputs, expectedDestinationIdentity: expected)
        showPreview(StagedBatch(
            approvedRecipe: target,
            inputs: batch.inputs,
            plan: planned,
            origin: batch.origin,
            jobID: batch.jobID,
            jobPartIndex: batch.jobPartIndex
        ))
    }

    func clearBatch(reviewing id: UUID? = nil) {
        guard !phase.isRunning, activeTask == nil, !isChangingDraft,
              id == nil || id == stagedBatch?.id || id == phase.finishedSummary?.id else { return }
        nextStagingGeneration()
        pendingPart = nil
        stagedBatch = nil
        actionNotice = nil
        phase = .idle
    }

    @discardableResult
    func startRun(
        reviewing id: UUID? = nil,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil,
        afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)? = nil,
        afterArchiveCommit: (@Sendable () -> Void)? = nil,
        beforeTransferWrite: (@Sendable () -> Void)? = nil,
        afterTransferWrite: (@Sendable () -> Void)? = nil,
        afterDraftAdvance: (@Sendable () -> Void)? = nil,
        afterJournalBegin: (@Sendable () -> Void)? = nil
    ) -> Task<Void, Never>? {
        guard !phase.isRunning, activeTask == nil, !isPicking, !isReviewingPart, !isChangingDraft else { return nil }
        guard let batch = stagedBatch, batch.plan.canRun else { return nil }
        guard id == nil || batch.id == id else { return nil }
        if batch.origin.transfer != nil, batch.plan.part?.remainingReadyCount != 0 { return nil }
        if let part = batch.plan.part {
            guard id == batch.id else { return nil }
            return planPart(recipe: batch.approvedRecipe, inputs: batch.inputs, expected: batch.plan.destinationIdentity,
                            limit: part.limit) { [weak self] checked in
                guard let self, self.stagedBatch?.id == batch.id else { return nil }
                if checked != batch.plan {
                    self.showPreview(StagedBatch(approvedRecipe: batch.approvedRecipe, inputs: batch.inputs, plan: checked,
                                                 origin: batch.origin, jobID: batch.jobID,
                                                 jobPartIndex: batch.jobPartIndex))
                    self.actionNotice = ActionNotice(kind: .warning, message: L10n.s("Files, destination, or output names changed. Review the updated preview before running."))
                    return nil
                }
                return self.runApproved(batch, beforeEachItem: beforeEachItem, afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                                        afterArchiveCommit: afterArchiveCommit, beforeTransferWrite: beforeTransferWrite,
                                        afterTransferWrite: afterTransferWrite, afterDraftAdvance: afterDraftAdvance,
                                        afterJournalBegin: afterJournalBegin)
            }
        }
        return runApproved(batch, beforeEachItem: beforeEachItem, afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                           afterArchiveCommit: afterArchiveCommit, beforeTransferWrite: beforeTransferWrite,
                           afterTransferWrite: afterTransferWrite, afterDraftAdvance: afterDraftAdvance,
                           afterJournalBegin: afterJournalBegin)
    }

    private func runApproved(
        _ batch: StagedBatch,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)?,
        afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)?,
        afterArchiveCommit: (@Sendable () -> Void)?,
        beforeTransferWrite: (@Sendable () -> Void)?,
        afterTransferWrite: (@Sendable () -> Void)?,
        afterDraftAdvance: (@Sendable () -> Void)?,
        afterJournalBegin: (@Sendable () -> Void)?
    ) -> Task<Void, Never>? {
        // Lock execution strictly to the approved snapshot plan so subsequent
        // Settings edits or selection changes cannot alter or duplicate the job.
        let approvedPlan = batch.plan
        // A recovered transfer is the durable identity of its approved part.
        // Reuse it on explicit reapproval so the journal/archive ownership
        // reconciliation remains tied to the same batch instead of minting an
        // unrelated identity. Fresh approvals still receive a fresh identity.
        let jobID = batch.origin.transfer?.batchID ?? UUID()
        let historyStorage = historyStore.storage
        let approvedTransfer: DropRecipePartTransfer?
        if batch.origin.usesDurableHandoff {
            do {
                approvedTransfer = try DropRecipePartTransfer.make(batchID: jobID, recipe: approvedPlan.recipe,
                    destinationIdentity: approvedPlan.destinationIdentity, inputs: approvedPlan.items.map(\.input),
                    limit: approvedPlan.part?.limit ?? approvedPlan.readyCount, jobID: batch.jobID,
                    jobPartIndex: batch.jobPartIndex)
            } catch {
                actionNotice = ActionNotice(kind: .warning,
                                            message: L10n.s((error as? DropRecipeDraftError ?? .write).messageKey))
                return nil
            }
        } else {
            approvedTransfer = nil
        }
        nextStagingGeneration()
        historyStore.setRunError(nil)
        startedJobCount += 1
        stagedBatch = nil
        actionNotice = nil
        phase = .running(ActiveJob(
            id: jobID,
            recipe: approvedPlan.recipe,
            progress: DropRecipeRunProgress(completed: 0, total: approvedPlan.items.count, currentFilename: nil)
        ))

        let task = Task { [weak self] in
            let journal = DropRecipeRunner.JournalHooks(
                batchID: jobID,
                storage: historyStorage,
                onHistoryChange: { [weak self] outcome, stopped in
                    guard let self else { return }
                    self.historyStore.apply(outcome.snapshot)
                    if let key = outcome.errorKey {
                        let message = L10n.s(key)
                        self.historyStore.setRunError(stopped
                            ? L10n.f("Batch stopped before the remaining files could run. %@", message)
                            : message)
                    }
                },
                afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                afterArchiveCommit: afterArchiveCommit,
                draft: batch.origin.draft,
                transfer: approvedTransfer,
                replacingTransfer: batch.origin.transfer,
                jobID: batch.jobID,
                jobPartIndex: batch.jobPartIndex,
                beforeTransferWrite: beforeTransferWrite,
                afterTransferWrite: afterTransferWrite,
                afterDraftAdvance: afterDraftAdvance,
                afterJournalBegin: afterJournalBegin
            )
            let summary = await DropRecipeRunner.execute(
                plan: approvedPlan,
                journal: journal,
                progress: { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, case .running(let current) = self.phase, current.id == jobID else { return }
                        self.phase = .running(ActiveJob(id: jobID, recipe: current.recipe, progress: update))
                    }
                },
                beforeEachItem: beforeEachItem
            )
            guard let self, self.phase.activeJob?.id == jobID else { return }
            if batch.origin.usesDurableHandoff {
                self.transferInspection = await historyStorage.inspectTransfer()
            }
            var continuingDraft: DropRecipeDraft?
            if batch.origin.usesDurableHandoff {
                let current = await historyStorage.loadDraft()
                self.draftState = current
                if let previous = batch.origin.draft,
                   case .saved(let saved) = current, saved.recipe == previous.recipe,
                   Set(saved.sources.map(\.id)).isSubset(of: Set(previous.sources.map(\.id))) {
                    continuingDraft = saved
                }
            }
            if let part = approvedPlan.part, !batch.origin.usesDurableHandoff || self.historyStore.runError == nil {
                let included = Set(approvedPlan.items.map(\.id))
                // Only a durably finished cancellation can be resumed from the
                // live list. Otherwise the approved part belongs to Recent.
                let cancelled = self.historyStore.runError == nil
                    ? Set(summary.reports.filter { $0.status == .cancelled }.map(\.id)) : []
                let remaining = batch.inputs.filter { !included.contains($0.id) || cancelled.contains($0.id) }
                if !remaining.isEmpty {
                    // The next approved part's position continues the durable
                    // chain: the finished part's own index + 1, with the root
                    // implicitly 1. A pre-index continuation leaves it nil so
                    // the job stays honestly unordered rather than guessed.
                    let finishedIndex = summary.jobPartIndex ?? (summary.jobID == nil ? 1 : nil)
                    self.pendingPart = PendingPart(recipe: approvedPlan.recipe, destinationIdentity: approvedPlan.destinationIdentity,
                                                   inputs: remaining, limit: part.limit, draft: continuingDraft,
                                                   jobID: summary.jobID ?? summary.id,
                                                   jobPartIndex: finishedIndex.map { $0 + 1 })
                }
            }
            if approvedPlan.part != nil, self.historyStore.runError != nil {
                self.actionNotice = ActionNotice(kind: .warning, message: L10n.s("Check Recent and the destination for the approved part. Its files were not put back in the staged list."))
            }
            self.nextStagingGeneration()
            self.activeTask = nil
            self.phase = .finished(summary)
        }
        activeTask = task
        return task
    }

    func cancelRun(id: UUID? = nil) {
        guard id == nil || phase.activeJob?.id == id else { return }
        activeTask?.cancel()
    }

    func retryFinishedAction(for summary: DropRecipeSummary) -> (() -> Void)? {
        guard summary.failedCount > 0, pendingPart == nil else { return nil }
        return { [weak self] in
            guard let self, self.phase.finishedSummary?.id == summary.id,
                  let record = DropRecipeBatchRecord(summary: summary) else { return }
            self.prepareRetryFailed(for: record)
        }
    }

    /// Revalidates live `FileIdentity` for every succeeded output in the active
    /// finished summary before revealing. Never passes missing or replaced
    /// same-path impostors to Finder.
    @discardableResult
    func revealSucceededOutputs(reviewing id: UUID? = nil) -> DropRecipeHistoryVerification.OutputRevealCheck? {
        guard case .finished(let summary) = phase, id == nil || summary.id == id else { return nil }
        return revealVerifiedOutputs(for: summary.reports)
    }

    /// Revalidates live `FileIdentity` for every succeeded output in a Recent
    /// Batch before revealing. Never passes missing or replaced outputs.
    @discardableResult
    func revealBatchOutputs(_ batch: DropRecipeBatchRecord) -> DropRecipeHistoryVerification.OutputRevealCheck {
        revealVerifiedOutputs(for: batch.reports)
    }

    /// Revalidates exactly one recorded successful output selected from a
    /// search result or batch row. A retained filename is only a clue; missing,
    /// replaced, unverifiable, unconfirmed, and non-output rows never reach Finder.
    @discardableResult
    func revealOutput(in batch: DropRecipeBatchRecord, reportID: UUID) -> DropRecipeHistoryVerification.FileStatus? {
        guard let report = batch.reports.first(where: { $0.id == reportID }),
              case .succeeded(let url, _, _) = report.status else { return nil }
        let status = DropRecipeHistoryVerification.verifyFile(url: url, expectedIdentity: report.outputIdentity)
        switch status {
        case .verified(let verifiedURL):
            revealOutputs([verifiedURL])
            actionNotice = nil
        case .missing:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs are no longer on disk."))
        case .replaced:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs were replaced by different files and won’t be revealed."))
        case .unverifiable:
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Saved outputs couldn’t be verified as the original files and won’t be revealed."))
        }
        return status
    }

    private func revealVerifiedOutputs(for reports: [DropRecipeItemReport]) -> DropRecipeHistoryVerification.OutputRevealCheck {
        let check = DropRecipeHistoryVerification.checkOutputs(for: reports)
        if !check.verifiedURLs.isEmpty {
            revealOutputs(check.verifiedURLs)
            if check.unverifiedCount > 0 {
                actionNotice = ActionNotice(
                    kind: .warning,
                    message: L10n.f("Revealed %lld verified outputs. %lld missing or replaced outputs were skipped.",
                                    check.verifiedURLs.count, check.unverifiedCount)
                )
            } else {
                actionNotice = nil
            }
        } else if check.totalSucceeded > 0 {
            let message: String
            if check.replacedCount > 0 && check.missingCount == 0 {
                message = L10n.s("Saved outputs were replaced by different files and won’t be revealed.")
            } else if check.missingCount > 0 && check.replacedCount == 0 {
                message = L10n.s("Saved outputs are no longer on disk.")
            } else {
                message = L10n.s("Saved outputs couldn’t be verified as the original files and won’t be revealed.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
        }
        return check
    }

    func deleteHistoryBatch(id: UUID) async {
        await historyStore.remove(id: id)
    }

    /// A Recent-card removal awaiting explicit confirmation. Captures the
    /// exact archive generation at tap time so a moved archive can refuse the
    /// confirmed delete without touching anything.
    struct PendingHistoryRemoval: Equatable, Sendable {
        let batchID: UUID
        let archiveRevision: Int
        let impact: DropRecipeJobReceipt.RemovalImpact
        /// The entry is a lone root whose proven saved remainder uses this
        /// card as its Recent shortcut — the draft itself is never touched.
        let remainderShortcut: Bool
    }

    @Published private(set) var pendingHistoryRemoval: PendingHistoryRemoval?

    /// The Recent card's remove action. Standalone entries delete immediately
    /// exactly as before; entries of a proven multipart job — and lone roots
    /// whose saved remainder is proven — wait for explicit confirmation.
    /// Returns true only when the entry was already removed.
    @discardableResult
    func requestHistoryRemoval(for batch: DropRecipeBatchRecord) async -> Bool {
        let impact = DropRecipeJobReceipt.removalImpact(for: batch, in: historyStore.batches)
        guard impact.members != nil else {
            if recentRemainderHandoff(for: batch, in: historyStore.batches) != nil {
                pendingHistoryRemoval = PendingHistoryRemoval(
                    batchID: batch.id, archiveRevision: historyStore.archiveRevision,
                    impact: impact, remainderShortcut: true)
                return false
            }
            await deleteHistoryBatch(id: batch.id)
            return true
        }
        pendingHistoryRemoval = PendingHistoryRemoval(
            batchID: batch.id, archiveRevision: historyStore.archiveRevision,
            impact: impact, remainderShortcut: false)
        return false
    }

    func cancelHistoryRemoval() {
        pendingHistoryRemoval = nil
    }

    /// Confirms the pending removal: revalidates the exact archive generation
    /// and entry captured when the dialog opened. A stale or moved archive
    /// refuses honestly — nothing is touched, including unrelated entries.
    @discardableResult
    func confirmHistoryRemoval() async -> Bool {
        guard let pending = pendingHistoryRemoval else { return false }
        pendingHistoryRemoval = nil
        guard historyStore.archiveRevision == pending.archiveRevision,
              historyStore.batches.contains(where: { $0.id == pending.batchID }) else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s(
                "History changed since the confirmation. Nothing was removed — try again."))
            return false
        }
        await historyStore.remove(id: pending.batchID)
        return true
    }

    /// Plain-language explanation for the removal confirmation: what is
    /// forgotten, what remains, and that files and saved remainders stay.
    static func historyRemovalMessage(for pending: PendingHistoryRemoval) -> String {
        if pending.remainderShortcut {
            return L10n.s("This batch has a saved remainder waiting for review. Removing only this entry loses its Recent shortcut — the saved draft itself is not deleted or changed. Source files and exported outputs are not deleted.")
        }
        guard let members = pending.impact.members else { return "" }
        if pending.impact.isRoot {
            return L10n.f("This entry anchors a multi-part job. Removing only it leaves %lld other part(s) in Recent as individual entries — the combined job view and job receipt will no longer include them. Source files, exported outputs, and saved remainders are not deleted.",
                          members.count - 1)
        }
        if let partIndex = pending.impact.partIndex {
            return L10n.f("This entry is approved part %lld of a multi-part job. Removing only it leaves the other parts in Recent; the job receipt will show the gap instead of this part. Source files, exported outputs, and saved remainders are not deleted.",
                          partIndex)
        }
        return L10n.s("This entry is part of a multi-part job. Removing only it leaves the other parts in Recent; the job receipt will show the gap instead of this part. Source files, exported outputs, and saved remainders are not deleted.")
    }

    func clearAllHistory() async {
        await historyStore.clearAll()
    }

    // MARK: - Default native pickers

    static func defaultPickDestination(current: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = L10n.s("Choose Destination Folder")
        panel.prompt = L10n.s("Choose")
        if let current, FileManager.default.fileExists(atPath: current.path) {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func defaultPickInputFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg]
        panel.title = L10n.s("Choose Screenshots")
        panel.prompt = L10n.s("Add to Recipe")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }
}

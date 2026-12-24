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
    /// Opening a draft or an interrupted part checks every file before the
    /// preview appears, up to 10,000 of them. Nil once a preview or summary is
    /// up, because those show this check themselves.
    var recordCheckLabel: String? {
        guard isReviewingPart, stagedBatch == nil, phase.finishedSummary == nil else { return nil }
        return L10n.s("Checking files and output names…")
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
    static func isFileTrayBacked(_ item: ClipboardItem) -> Bool {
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

// MARK: - Shared presentation components (reused by Settings and everyday runner)

enum DropRecipeWorkflowUI {
    static let accent = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let cardStroke = Color.primary.opacity(0.09)
    static let quietFill = Color.primary.opacity(0.035)
}

struct DropRecipeWorkflowCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(DropRecipeWorkflowUI.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 1)
            )
    }
}

struct DropRecipeProgressiveSection<Content: View>: View {
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color
    let initiallyExpanded: Bool
    @ViewBuilder var content: () -> Content
    @State private var expanded: Bool

    init(title: String, count: Int, systemImage: String, tint: Color,
         initiallyExpanded: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.count = count
        self.systemImage = systemImage
        self.tint = tint
        self.initiallyExpanded = initiallyExpanded
        self.content = content
        self._expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(.top, 6)
                .padding(.leading, 2)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 6)
                Text(String(count))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.12), in: Capsule())
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .tint(Color.secondary)
        .accessibilityLabel(title)
        .accessibilityValue(String(count))
        .accessibilityHint(expanded ? L10n.s("Collapse details") : L10n.s("Expand details"))
    }
}

struct DropRecipeNoticeBanner: View {
    let notice: DropRecipeSession.ActionNotice
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.kind == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(notice.kind == .warning ? DroppyUI.amber : DroppyUI.mint)
            Text(notice.message)
                .font(.system(size: 11))
                .foregroundStyle(notice.kind == .warning ? DroppyUI.amber : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A 20pt target in a 14pt slot, so the cross stays on the first
            // line of text and a one-line banner keeps its height.
            .padding(-3)
            .accessibilityLabel(L10n.s("Dismiss notice"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (notice.kind == .warning ? DroppyUI.amber : DroppyUI.mint).opacity(0.11),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }
}

struct DropRecipeDropZone: View {
    let recipeName: String
    var compact: Bool = false
    @Binding var isTargeted: Bool
    let onDrop: ([NSItemProvider]) -> Bool
    let onChooseFiles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isTargeted ? DropRecipeWorkflowUI.accent : Color.primary.opacity(0.2),
                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.25, dash: isTargeted ? [] : [7, 5])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isTargeted ? DroppyUI.mint.opacity(0.1) : DropRecipeWorkflowUI.quietFill)
                    )
                VStack(spacing: 5) {
                    Image(systemName: isTargeted ? "arrow.down.doc.fill" : "wand.and.stars")
                        .font(.system(size: compact ? 17 : 20, weight: .semibold))
                        .foregroundStyle(isTargeted ? DropRecipeWorkflowUI.accent : Color.primary)
                    Text(L10n.f("Drop PNG or JPEG files for %@", recipeName))
                        .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Preview filenames first. Originals are never modified."))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .allowsHitTesting(false)
            }
            // A minimum, so a long recipe name or translation grows the zone
            // instead of pressing against its border.
            .frame(minHeight: compact ? 98 : 112)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: onDrop)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.f("Drop PNG or JPEG files for %@", recipeName))
            .accessibilityHint(L10n.s("Preview filenames first. Originals are never modified."))

            HStack(spacing: 8) {
                Button(action: onChooseFiles) {
                    Label(L10n.s("Choose screenshots…"), systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                Spacer(minLength: 0)
            }
        }
    }
}

struct DropRecipePreviewCard: View {
    let plan: DropRecipePlan
    let drift: DropRecipeSession.StagedDrift?
    var origin: DropRecipeSession.StagedOrigin = .fresh
    var compact: Bool = false
    var onOpenEditor: (() -> Void)? = nil
    let onApplySelected: () -> Void
    let onClear: () -> Void
    let onRun: () -> Void
    let onPreviewPart: (Int) -> Void
    let onChoosePartDestination: () -> Void
    let isReviewingPart: Bool
    let onSaveDraft: () -> Void
    let saveDraftBlocker: DropRecipeSession.StagedDraftSaveBlocker?
    let isChangingDraft: Bool
    @State private var partSizeText: String

    init(
        batch: DropRecipeSession.StagedBatch, session: DropRecipeSession, compact: Bool,
        onOpenEditor: (() -> Void)? = nil
    ) {
        self.plan = batch.plan
        self.drift = session.stagedDrift
        self.origin = batch.origin
        self.isReviewingPart = session.isReviewingPart
        self.compact = compact
        self.onOpenEditor = onOpenEditor
        self.onApplySelected = { session.applySelectedRecipeToStagedBatch(reviewing: batch.id) }
        self.onClear = { session.clearBatch(reviewing: batch.id) }
        self.onRun = { session.startRun(reviewing: batch.id) }
        self.onPreviewPart = { session.previewPart(limit: $0, reviewing: batch.id) }
        self.onChoosePartDestination = { session.choosePartDestination(reviewing: batch.id) }
        self.onSaveDraft = { Task { await session.saveStagedBatchAsDraft(reviewing: batch.id) } }
        self.saveDraftBlocker = session.stagedDraftSaveBlocker(for: batch)
        self.isChangingDraft = session.isChangingDraft
        self._partSizeText = State(initialValue: String(batch.plan.part?.limit ?? DropRecipeHistoryStore.maxReportsPerBatch))
    }

    private var isPartPreview: Bool { plan.part != nil || plan.readyOverflowCount > 0 }
    private var requestedPartSize: Int? {
        guard let count = Int(partSizeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(count) else { return nil }
        return count
    }

    private var previewTitle: String {
        if origin.transfer != nil { return L10n.s("Interrupted part preview") }
        if origin.draft != nil { return L10n.s("Saved draft preview") }
        if plan.part != nil { return L10n.s("Part preview") }
        return switch origin {
        case .fresh: L10n.s("Dry-run preview")
        case .retryFailed: L10n.s("Retry failed preview")
        case .runRemaining: L10n.s("Remaining files preview")
        case .savedDraft: L10n.s("Saved draft preview")
        case .interruptedTransfer: L10n.s("Interrupted part preview")
        }
    }

    private var primaryActionTitle: String {
        if plan.part != nil { return L10n.s("Run Reviewed Part") }
        return switch origin {
        case .fresh: L10n.s("Run Recipe")
        case .retryFailed: L10n.s("Run Retry")
        case .runRemaining: L10n.s("Run Remaining")
        case .savedDraft, .interruptedTransfer: L10n.s("Run Reviewed Part")
        }
    }

    private var readyItems: [DropRecipePlanItem] { plan.items.filter(\.isReady) }
    private var directlyReadyItems: [DropRecipePlanItem] { readyItems.filter { !$0.isCollisionRenamed } }
    private var renamedItems: [DropRecipePlanItem] { readyItems.filter(\.isCollisionRenamed) }
    private var skippedItems: [DropRecipePlanItem] { plan.items.filter { !$0.isReady } }

    private var eligibilityPill: some View {
        Text(L10n.f("%lld ready to save", plan.readyCount))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(plan.canRun ? DropRecipeWorkflowUI.accent : DropRecipeWorkflowUI.warning)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background((plan.canRun ? DropRecipeWorkflowUI.accent : DropRecipeWorkflowUI.warning).opacity(0.13), in: Capsule())
            .accessibilityLabel(L10n.f("%lld files are ready to save", plan.readyCount))
    }

    private var recipeDestinationOverview: some View {
        VStack(alignment: .leading, spacing: 8) {
            overviewRow(systemImage: "slider.horizontal.3",
                        label: L10n.s("Recipe"),
                        value: plan.recipe.name,
                        detail: plan.recipe.shortSummary,
                        missing: false)
            overviewRow(systemImage: "folder",
                        label: L10n.s("Destination"),
                        value: plan.recipe.destinationURL?.lastPathComponent ?? L10n.s("No destination selected"),
                        detail: plan.recipe.destinationURL?.deletingLastPathComponent().path
                            ?? L10n.s("Choose a destination before running this recipe."),
                        missing: plan.recipe.destinationURL == nil)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DropRecipeWorkflowUI.quietFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func overviewRow(systemImage: String, label: String, value: String, detail: String?, missing: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(missing ? DropRecipeWorkflowUI.warning : Color.secondary)
                .frame(width: 15)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text(value)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(missing ? DropRecipeWorkflowUI.warning : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(value)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(detail)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                headerBlock
                Divider().opacity(0.25)
                VStack(alignment: .leading, spacing: 10) {
                    recipeDestinationOverview

                    if isPartPreview {
                        partControls
                    }
                    if plan.items.count > DropRecipeHistoryStore.maxReportsPerBatch, plan.canRun {
                        Text(L10n.f("Recent keeps a report for each ready file (%lld) and summarizes skipped files (%lld) by reason.",
                                    plan.readyCount, plan.unsupportedCount))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if case .retryFailed(let retryContext) = origin, retryContext.totalExcluded > 0 {
                        warningBlock(
                            systemImage: "exclamationmark.shield.fill",
                            message: L10n.f("%lld failed files couldn’t be confirmed as originals (missing or replaced) and were excluded. Restage them manually to run again.",
                                            retryContext.totalExcluded),
                            names: retryContext.excludedNames
                        )
                    }

                    if case .runRemaining(let remainderContext) = origin {
                        if remainderContext.unconfirmedCount > 0 {
                            warningBlock(
                                systemImage: "questionmark.circle.fill",
                                message: L10n.f("%lld interrupted files stopped mid-file and were excluded because their outcome can’t be proven. Check the destination folder and restage manually if needed.",
                                                remainderContext.unconfirmedCount),
                                names: remainderContext.unconfirmedNames
                            )
                        }
                        if remainderContext.totalExcludedSources > 0 {
                            warningBlock(
                                systemImage: "exclamationmark.shield.fill",
                                message: L10n.f("%lld remaining files couldn’t be confirmed as originals (missing or replaced) and were excluded. Restage them manually to run again.",
                                                remainderContext.totalExcludedSources),
                                names: remainderContext.excludedNames
                            )
                        }
                    }

                    if !origin.usesDurableHandoff, let drift {
                        driftBanner(drift)
                    }
                }
                .padding(12)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(L10n.s("Files"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .textCase(.uppercase)
                        Spacer(minLength: 4)
                        if plan.collisionCount > 0 || plan.unsupportedCount > 0 {
                            Text(L10n.f("%lld ready · %lld renamed · %lld skipped",
                                        plan.readyCount, plan.collisionCount, plan.unsupportedCount))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                        } else {
                            Text(L10n.f("%lld ready to save", plan.readyCount))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(DropRecipeWorkflowUI.accent)
                                .monospacedDigit()
                        }
                    }
                    Group {
                        if (compact || isPartPreview) && plan.items.count > 5 {
                            ScrollView(.vertical) { itemList }
                                .frame(maxHeight: 150)
                        } else if plan.items.count > 10 {
                            ScrollView(.vertical) { itemList }
                                .frame(maxHeight: 340)
                        } else {
                            itemList
                        }
                    }
                }
                .padding(12)

                if !plan.validationIssues.isEmpty {
                    Divider().opacity(0.25)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.validationIssues, id: \.self) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                                    .accessibilityHidden(true)
                                Text(issue == .destinationIdentityUnverified && plan.part != nil
                                     ? L10n.s("The original destination could not be verified. Use Change Destination to choose a folder and review again.")
                                     : issue.message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if plan.part == nil, let onOpenEditor {
                            Button(L10n.s("Edit in Settings…"), action: onOpenEditor)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }

                if let saveDraftBlocker {
                    Text(DropRecipeSession.stagedDraftSaveBlockerMessage(saveDraftBlocker))
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                Divider().opacity(0.25)
                actionBar
            }
        }
    }

    private var headerBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: origin.usesDurableHandoff ? "tray.and.arrow.down.fill" : "doc.text.magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DropRecipeWorkflowUI.accent)
                .frame(width: 30, height: 30)
                .background(DropRecipeWorkflowUI.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(previewTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Text(L10n.s("Review the exact output names before anything is written."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                eligibilityPill
                if plan.collisionCount > 0 || plan.unsupportedCount > 0 {
                    Text(L10n.f("%lld renamed · %lld skipped", plan.collisionCount, plan.unsupportedCount))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
    }

    private func warningBlock(systemImage: String, message: String, names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !names.isEmpty {
                Text(names.joined(separator: ", "))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(names.joined(separator: ", "))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var partControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let part = plan.part {
                HStack(spacing: 8) {
                    Label(L10n.f("%lld selected · %lld remaining · %lld skipped",
                                 plan.readyCount, part.remainingReadyCount, plan.unsupportedCount),
                          systemImage: "square.stack.3d.up")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    if part.remainingReadyCount > 0 {
                        TagPill(text: L10n.s("Each part needs its own approval."), tint: DroppyUI.amber)
                    }
                }
            } else {
                Text(L10n.f("%lld ready files, %lld over the limit of %lld. Review part of the list; the rest stays staged.",
                            plan.readyCount, plan.readyOverflowCount, DropRecipeHistoryStore.maxReportsPerBatch))
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(origin.transfer != nil
                 ? L10n.s("Review all recovered files together. Closing this preview keeps the interrupted part saved; it never starts automatically.")
                 : (origin.draft == nil
                    ? L10n.s("Unapproved files stay staged only while Droppy is open unless you save them. Recent only recovers the journaled part.")
                    : L10n.s("Approval saves the reviewed part in a durable handoff before its journal. If Droppy stops there, you can review it again; nothing starts automatically.")))
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.s("Ready files to select, in staging order:"))
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondary)
            HStack(spacing: 8) {
                TextField(L10n.s("Ready files in this part"), text: $partSizeText)
                    .labelsHidden()
                    .frame(width: 62)
                    .accessibilityLabel(L10n.s("Ready files in this part"))
                    .accessibilityHint(L10n.f("Enter a number from 1 to %lld.", DropRecipeHistoryStore.maxReportsPerBatch))
                    .onSubmit(reviewRequestedPart)
                    .disabled(isReviewingPart || origin.transfer != nil)
                Button(L10n.s("Review Part"), action: reviewRequestedPart)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(requestedPartSize == nil || isReviewingPart || origin.transfer != nil)
                if plan.part != nil {
                    Button(L10n.s("Change Destination…"), action: onChoosePartDestination)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isReviewingPart)
                }
                Spacer(minLength: 0)
            }
            if isReviewingPart {
                ProgressView(L10n.s("Checking files and output names…"))
                    .controlSize(.small)
            } else if requestedPartSize == nil {
                Text(L10n.f("Enter a number from 1 to %lld.", DropRecipeHistoryStore.maxReportsPerBatch))
                    .font(.system(size: 10.5))
                    .foregroundStyle(DroppyUI.amber)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DropRecipeWorkflowUI.quietFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func reviewRequestedPart() {
        if !isReviewingPart, let requestedPartSize { onPreviewPart(requestedPartSize) }
    }

    @ViewBuilder
    private func driftBanner(_ drift: DropRecipeSession.StagedDrift) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
                Text(driftMessage(drift))
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let buttonTitle = driftActionTitle(drift) {
                Button(buttonTitle, action: onApplySelected)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isReviewingPart)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func driftMessage(_ drift: DropRecipeSession.StagedDrift) -> String {
        switch drift {
        case .settingsEdited:
            if plan.part != nil { return L10n.s("This part uses the settings shown here, which differ from the saved recipe.") }
            return L10n.f("Settings for %@ changed after staging. This preview stays locked to the earlier settings.", plan.recipe.name)
        case .selectionChanged(let selected):
            return L10n.f("This preview is staged for %@. Selected recipe is now %@.", plan.recipe.name, selected.name)
        case .recipeDeleted:
            return L10n.f("%@ was removed from saved recipes. You can still run this preview or clear it.", plan.recipe.name)
        }
    }

    private func driftActionTitle(_ drift: DropRecipeSession.StagedDrift) -> String? {
        switch drift {
        case .settingsEdited:
            return L10n.s("Update Preview")
        case .selectionChanged(let selected):
            return L10n.f("Switch Preview to %@", selected.name)
        case .recipeDeleted(let replacement):
            return replacement.map { L10n.f("Switch Preview to %@", $0.name) }
        }
    }

    private func displayName(for item: DropRecipePlanItem) -> String {
        let duplicates = Dictionary(grouping: plan.items, by: { $0.sourceName })
        guard (duplicates[item.sourceName]?.count ?? 0) > 1 else { return item.sourceName }
        let parent = item.input.url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? item.sourceName : "\(parent)/\(item.sourceName)"
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !directlyReadyItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Ready to save"), count: directlyReadyItems.count,
                                             systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent,
                                             initiallyExpanded: true) {
                    ForEach(directlyReadyItems) { item in
                        readyPreviewRow(item)
                    }
                }
            }
            if !renamedItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Will be renamed"), count: renamedItems.count,
                                             systemImage: "textformat.abc", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    ForEach(renamedItems) { item in
                        readyPreviewRow(item)
                    }
                }
            }
            if !skippedItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Skipped files"), count: skippedItems.count,
                                             systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    ForEach(skippedItems) { item in
                        skippedPreviewRow(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func readyPreviewRow(_ item: DropRecipePlanItem) -> some View {
        if case .ready(let proposed, _, let renamed) = item.outcome {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DropRecipeWorkflowUI.accent)
                    .accessibilityHidden(true)
                Text(displayName(for: item))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(displayName(for: item))
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
                Text(proposed)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(proposed)
                Spacer(minLength: 4)
                if renamed {
                    TagPill(text: L10n.s("Renamed"), tint: DropRecipeWorkflowUI.warning)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func skippedPreviewRow(_ item: DropRecipePlanItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DropRecipeWorkflowUI.warning)
                .accessibilityHidden(true)
            Text(displayName(for: item))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(displayName(for: item))
            Spacer(minLength: 4)
            if case .unsupported(let reason) = item.outcome {
                Text(reason.message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(DropRecipeWorkflowUI.warning)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            if !origin.usesDurableHandoff, plan.part == nil, plan.readyOverflowCount == 0 {
                Button(L10n.s("Save Draft"), action: onSaveDraft)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(saveDraftBlocker != nil || isChangingDraft)
                    .help(saveDraftBlocker.map(DropRecipeSession.stagedDraftSaveBlockerMessage) ?? L10n.s("Save this reviewed selection without running it"))
            }
            if isPartPreview {
                if origin.transfer != nil {
                    Button(L10n.s("Close Part Preview"), action: onClear)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                } else if origin.draft != nil {
                    Button(L10n.s("Close Draft Preview"), action: onClear)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                } else {
                    DropRecipeClearPartsButton(onClear: onClear)
                }
            } else {
                Button(L10n.s("Clear"), action: onClear)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }
            Spacer(minLength: 8)
            if plan.part != nil {
                Button(action: onRun) {
                    Label(primaryActionTitle, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(DroppyUI.mint)
                .controlSize(.large)
                .disabled(!plan.canRun || isReviewingPart || requestedPartSize != plan.part?.limit
                          || (origin.transfer != nil && plan.part?.remainingReadyCount != 0))
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityHint(L10n.s("Starts only the files shown as ready in this preview."))
            } else if !isPartPreview {
                Button(action: onRun) {
                    Label(primaryActionTitle, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(DroppyUI.mint)
                .controlSize(.large)
                .disabled(!plan.canRun)
                .keyboardShortcut(.defaultAction)
                .accessibilityHint(L10n.s("Starts only the files shown as ready in this preview."))
            }
        }
        .padding(12)
    }
}

private struct DropRecipeClearPartsButton: View {
    let onClear: () -> Void
    @State private var confirmsClear = false

    var body: some View {
        Button(L10n.s("Clear Staged Files…")) { confirmsClear = true }
            .alert(L10n.s("Clear the staged file list?"), isPresented: $confirmsClear) {
                Button(L10n.s("Clear"), role: .destructive, action: onClear)
                Button(L10n.s("Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.s("Only the staged list is removed. Recent and exported files are unchanged."))
            }
    }
}

/// The top row of the saved-draft and interrupted-part cards. While their
/// files are being checked, a spinner takes the status pill's place.
private struct DropRecipeRecordHeader: View {
    let title: String
    let tint: Color
    var status: String?
    var checkLabel: String?

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let checkLabel {
                ProgressView()
                    .controlSize(.small)
                    .help(checkLabel)
                    .accessibilityLabel(checkLabel)
            } else if let status {
                TagPill(text: status, tint: tint)
            }
        }
        .padding(12)
    }
}

private struct DropRecipeFolderRow: View {
    let path: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text(path)
                .font(.system(size: 10.5))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Color.secondary)
        .help(path)
    }
}

struct DropRecipeTransferCard: View {
    @ObservedObject var session: DropRecipeSession
    @State private var discard: DropRecipeHistoryStorage.TransferInspection?

    var body: some View {
        Group {
            if session.stagedBatch?.origin.transfer == nil, let inspection = session.transferInspection {
                switch inspection {
                case .absent, .owned:
                    EmptyView()
                case .reviewable(let transfer, let overlapsDraft):
                    card(inspection: inspection, transfer: transfer,
                         title: L10n.s("Interrupted part"),
                         message: L10n.s("Droppy stopped after saving this part’s handoff but before writing its recovery journal. No files were exported. Review the part again or discard the record."),
                         overlapsDraft: overlapsDraft, canReview: true)
                case .unreadable:
                    card(inspection: inspection, transfer: nil,
                         title: L10n.s("Interrupted part needs review"),
                         message: L10n.s("The interrupted part record couldn’t be read. It won’t be restaged automatically. Check Recent and the destination before discarding it."),
                         overlapsDraft: false, canReview: false)
                case .unverifiable(let transfer, _):
                    card(inspection: inspection, transfer: transfer,
                         title: L10n.s("Interrupted part needs review"),
                         message: L10n.s("Droppy can’t prove whether this part started. It won’t be restaged automatically. Check Recent and the destination before discarding it or running another batch."),
                         overlapsDraft: false, canReview: false)
                }
            }
        }
        .alert(L10n.s("Discard the interrupted part record?"), isPresented: Binding(
            get: { discard != nil },
            set: { if !$0 { discard = nil } }
        ), presenting: discard) { expected in
            Button(L10n.s("Discard"), role: .destructive) {
                discard = nil
                Task { await session.discardTransfer(expected: expected) }
            }
            Button(L10n.s("Cancel"), role: .cancel) { discard = nil }
        } message: { expected in
            if case .reviewable(_, true) = expected {
                Text(L10n.s("Only the interrupted-part record is removed. The same files remain in the saved draft; files, exports, and Recent are unchanged."))
            } else {
                Text(L10n.s("Only the interrupted-part record is removed. Files, exports, the saved draft, and Recent are unchanged."))
            }
        }
    }

    private func card(inspection: DropRecipeHistoryStorage.TransferInspection,
                      transfer: DropRecipePartTransfer?, title: String, message: String,
                      overlapsDraft: Bool, canReview: Bool) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                DropRecipeRecordHeader(title: title, tint: DroppyUI.amber,
                                       status: canReview ? L10n.s("Needs review") : nil,
                                       checkLabel: session.recordCheckLabel)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 6) {
                    if let transfer, let recipe = transfer.recipe {
                        Text(L10n.f("Pending files: %lld · %@", transfer.sources.count, recipe.name))
                            .font(.system(size: 11, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if let path = recipe.destinationPath { DropRecipeFolderRow(path: path) }
                    }
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if overlapsDraft {
                        Text(L10n.s("The same files are also still in the saved draft."))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().opacity(0.25)

                HStack(spacing: 8) {
                    if canReview, let transfer {
                        Button(L10n.s("Review Interrupted Part")) { Task { await session.openTransfer(transfer) } }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .controlSize(.small)
                            .disabled(!session.canOpenTransfer)
                    }
                    Button(L10n.s("Discard Part…")) { discard = inspection }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!session.canDiscardTransfer)
                    Spacer(minLength: 0)
                }
                .padding(12)
            }
        }
    }
}

struct DropRecipeSavedDraftCard: View {
    @ObservedObject var session: DropRecipeSession
    @State private var discard: DropRecipeHistoryStorage.DraftState?

    var body: some View {
        if session.stagedBatch?.origin.draft == nil, let state = session.draftState, state != .absent {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 0) {
                    // No pill on a readable draft: nothing about it has been
                    // checked until it is opened.
                    DropRecipeRecordHeader(title: L10n.s("Saved draft"),
                                           tint: state == .unreadable ? DroppyUI.amber : DroppyUI.mint,
                                           status: state == .unreadable ? L10n.s("Needs review") : nil,
                                           checkLabel: session.hasUnresolvedTransfer ? nil : session.recordCheckLabel)

                    Divider().opacity(0.25)

                    VStack(alignment: .leading, spacing: 6) {
                        if case .saved(let draft) = state, let recipe = draft.recipe {
                            Text(L10n.f("Pending files: %lld · %@", draft.sources.count, recipe.name))
                                .font(.system(size: 11, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                            if let path = recipe.destinationPath { DropRecipeFolderRow(path: path) }
                            Text(L10n.s("Opening a draft checks the originals and destination. It does not run anything."))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                                    .accessibilityHidden(true)
                                Text(L10n.s(DropRecipeDraftError.unreadable.messageKey))
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        if case .saved(let draft) = state {
                            Button(L10n.s("Open Draft Preview")) { Task { await session.openDraft(draft) } }
                                .buttonStyle(.borderedProminent)
                                .tint(DroppyUI.mint)
                                .controlSize(.small)
                                .disabled(!session.canOpenDraft)
                        }
                        Button(L10n.s("Discard Draft…")) { discard = state }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!session.canDiscardDraft)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                }
            }
            .alert(L10n.s("Discard the saved draft?"), isPresented: Binding(
                get: { discard != nil },
                set: { if !$0 { discard = nil } }
            ), presenting: discard) { expected in
                Button(L10n.s("Discard"), role: .destructive) {
                    discard = nil
                    Task { await session.discardDraft(expected: expected) }
                }
                Button(L10n.s("Cancel"), role: .cancel) { discard = nil }
            } message: { _ in
                Text(L10n.s("Only the saved draft is removed. Staged files, exports, and Recent are unchanged."))
            }
        }
    }
}

struct DropRecipeRunningCard: View {
    let job: DropRecipeSession.ActiveJob
    let differsFromSelection: Bool
    var persistenceError: String? = nil
    let onCancel: () -> Void

    private var fraction: Double? { job.progress.transformProgress.fraction }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 30, height: 30)
                        .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.f("Running %@", job.recipe.name))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(job.recipe.name)
                        Text(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 6)
                    TagPill(text: L10n.s("Active job"), tint: DroppyUI.mint)
                    Button(L10n.s("Cancel"), action: onCancel)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(14)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView(value: fraction.map { min(max($0, 0), 1) })
                            .progressViewStyle(.linear)
                            .accessibilityLabel(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "")
                        if let fraction {
                            Text("\(Int((min(max(fraction, 0), 1) * 100).rounded()))%")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                    }

                    if let current = job.progress.currentFilename {
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.secondary)
                                .accessibilityHidden(true)
                            Text(current)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(current)
                        }
                    }

                    if let persistenceError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)
                            Text(persistenceError)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .combine)
                    } else {
                        Text(L10n.s("Closing this window keeps the job running while Droppy stays open."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if differsFromSelection {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .accessibilityHidden(true)
                            Text(L10n.s("Active job keeps its approved settings. Changes in Settings apply to future runs."))
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(14)
            }
        }
    }
}

struct DropRecipeSummaryCard: View {
    let summary: DropRecipeSummary
    var compact: Bool = false
    var persistenceError: String? = nil
    var onRetryFailed: (() -> Void)? = nil
    var pendingPartCount = 0
    var isReviewingPart = false
    var onPreviewNextPart: (() -> Void)? = nil
    var remainingIsSaved = false
    var onSaveRemaining: (() -> Void)? = nil
    var isSavingRemaining = false
    var onReceipt: (() -> Void)? = nil
    var onOpenRecent: (() -> Void)? = nil
    let onReveal: () -> Void
    let onDone: () -> Void

    private var wasStopped: Bool { summary.notAttemptedCount > 0 || summary.unconfirmedCount > 0 }
    private var resultKind: DropRecipeResultKind { DropRecipeResultKind(summary: summary) }

    private var countsText: String {
        if wasStopped {
            return L10n.f("%lld saved · %lld failed · %lld skipped · %lld not run",
                          summary.succeededCount, summary.failedCount, summary.skippedCount, summary.notAttemptedCount)
        }
        if summary.cancelledCount > 0 {
            return L10n.f("%lld saved · %lld failed · %lld skipped · %lld cancelled",
                          summary.succeededCount, summary.failedCount, summary.skippedCount, summary.cancelledCount)
        }
        return L10n.f("%lld saved · %lld failed · %lld skipped",
                      summary.succeededCount, summary.failedCount, summary.skippedCount)
    }

    private var savedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .succeeded = $0.status { return true }; return false }
    }
    private var failedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .failed = $0.status { return true }; return false }
    }
    private var skippedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .skipped = $0.status { return true }; return false }
    }
    private var attentionReports: [DropRecipeItemReport] {
        summary.reports.filter {
            switch $0.status {
            case .cancelled, .inProgress, .notAttempted, .unconfirmed: return true
            case .succeeded, .skipped, .failed: return false
            }
        }
    }

    private var outcomeMetrics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 92 : 108), spacing: 8)], spacing: 8) {
            if summary.succeededCount > 0 {
                outcomeMetric(title: L10n.s("Saved files"), count: summary.succeededCount,
                              systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent)
            }
            if summary.failedCount > 0 {
                outcomeMetric(title: L10n.s("Failed files"), count: summary.failedCount,
                              systemImage: "xmark.circle.fill", tint: DropRecipeWorkflowUI.danger)
            }
            if summary.skippedCount > 0 {
                outcomeMetric(title: L10n.s("Skipped files"), count: summary.skippedCount,
                              systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning)
            }
            if summary.notAttemptedCount > 0 {
                outcomeMetric(title: L10n.s("Not run"), count: summary.notAttemptedCount,
                              systemImage: "clock", tint: Color.secondary)
            }
            if summary.cancelledCount > 0 {
                outcomeMetric(title: L10n.s("Cancelled"), count: summary.cancelledCount,
                              systemImage: "stop.circle", tint: Color.secondary)
            }
            if summary.unconfirmedCount > 0 {
                outcomeMetric(title: L10n.s("Unconfirmed"), count: summary.unconfirmedCount,
                              systemImage: "questionmark.circle.fill", tint: DropRecipeWorkflowUI.warning)
            }
        }
    }

    private func outcomeMetric(title: String, count: Int, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            Text(String(count))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityValue(String(count))
    }

    private var nextActionExplanation: String? {
        if onPreviewNextPart != nil { return nil }
        if summary.failedCount > 0, onRetryFailed != nil {
            return L10n.s("Previewing retry includes only the failed files; nothing starts automatically.")
        }
        if summary.succeededCount > 0 {
            return L10n.s("Reveal opens only the saved output files in Finder.")
        }
        return nil
    }

    private var kindTint: Color {
        switch resultKind {
        case .success: return DroppyUI.mint
        case .blocked: return .red
        default: return DroppyUI.amber
        }
    }

    private var kindSymbol: String {
        switch resultKind {
        case .success: return "checkmark.circle.fill"
        case .blocked: return "exclamationmark.triangle.fill"
        default: return "stop.circle.fill"
        }
    }

    @ViewBuilder
    private var receiptButton: some View {
        if let onReceipt, DropRecipeReceiptRequest.summary(summary) != nil {
            Button(L10n.s("Receipt…"), action: onReceipt)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(L10n.s("Opens the receipt for this batch."))
        }
    }

    @ViewBuilder
    private var retryFailedButton: some View {
        if summary.failedCount > 0, let onRetryFailed {
            Button(action: onRetryFailed) {
                Label(L10n.s("Preview Retry Failed"), systemImage: "arrow.clockwise.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(DropRecipeWorkflowUI.warning)
            .controlSize(.small)
            .accessibilityHint(L10n.s("Stages only failed files for a new explicit preview."))
        }
    }

    @ViewBuilder
    private var revealButton: some View {
        if summary.succeededCount > 0 {
            if summary.failedCount > 0 {
                Button(action: onReveal) {
                    Label(L10n.s("Reveal in Finder"), systemImage: "folder.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
            } else {
                Button(action: onReveal) {
                    Label(L10n.s("Reveal in Finder"), systemImage: "folder.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(DropRecipeWorkflowUI.accent)
                .controlSize(.small)
                .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
            }
        }
    }

    @ViewBuilder
    private var doneButton: some View {
        if onPreviewNextPart != nil {
            DropRecipeClearPartsButton(onClear: onDone)
                .disabled(isSavingRemaining)
        } else {
            Button(L10n.s("Done"), action: onDone)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: kindSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(kindTint)
                        .frame(width: 30, height: 30)
                        .background(kindTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pendingPartCount > 0 && resultKind == .success ? L10n.s("Part complete") : resultKind.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(summary.recipeName)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(summary.recipeName)
                        Text(countsText)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    TagPill(text: resultKind.title, tint: kindTint)
                }
                .padding(14)

                VStack(alignment: .leading, spacing: 10) {
                    outcomeMetrics

                    if summary.unconfirmedCount > 0 {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "questionmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .accessibilityHidden(true)
                            Text(L10n.f("%lld unconfirmed", summary.unconfirmedCount))
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if let persistenceError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)
                            Text(persistenceError)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if let onPreviewNextPart {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(L10n.f("Still staged this session: %lld. Nothing else runs without approval.", pendingPartCount))
                                .font(.system(size: 11))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button(L10n.s("Preview Next Part"), action: onPreviewNextPart)
                                    .buttonStyle(.borderedProminent)
                                    .tint(DroppyUI.mint)
                                    .controlSize(.small)
                                    .disabled(isReviewingPart || isSavingRemaining)
                                if isReviewingPart {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text(L10n.s("Checking files and output names…"))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityLabel(L10n.s("Checking files and output names…"))
                                }
                                if !remainingIsSaved, !isSavingRemaining, let onSaveRemaining {
                                    Button(L10n.s("Save Remaining for Later"), action: onSaveRemaining)
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                                Spacer(minLength: 0)
                            }
                            if remainingIsSaved {
                                Text(L10n.s("The remaining files are saved as a local draft."))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.secondary)
                            } else if isSavingRemaining {
                                Text(L10n.s("Updating saved draft…"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DropRecipeWorkflowUI.quietFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)

                Divider().opacity(0.25)

                Group {
                    if (compact && summary.reports.count > 5) || summary.reports.count > 10 {
                        ScrollView(.vertical) {
                            reportList
                        }
                        .frame(maxHeight: compact ? 160 : 340)
                    } else {
                        reportList
                    }
                }
                .padding(12)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    if let nextActionExplanation {
                        Text(nextActionExplanation)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if compact {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                if let onOpenRecent {
                                    Button(L10n.s("Open in Recent"), action: onOpenRecent)
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .accessibilityHint(L10n.s("Open the finished batch in Recent"))
                                }
                                receiptButton
                                retryFailedButton
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 8) {
                                revealButton
                                Spacer(minLength: 4)
                                doneButton
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            if let onOpenRecent {
                                Button(L10n.s("Open in Recent"), action: onOpenRecent)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .accessibilityHint(L10n.s("Open the finished batch in Recent"))
                            }
                            receiptButton
                            retryFailedButton
                            revealButton
                            Spacer(minLength: 8)
                            doneButton
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private var reportList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !failedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Failed files"), count: failedReports.count,
                                             systemImage: "xmark.circle.fill", tint: DropRecipeWorkflowUI.danger,
                                             initiallyExpanded: true) {
                    DropRecipeReportList(reports: failedReports)
                }
            }
            if !savedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Saved files"), count: savedReports.count,
                                             systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent,
                                             initiallyExpanded: true) {
                    DropRecipeReportList(reports: savedReports)
                }
            }
            if !skippedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Skipped files"), count: skippedReports.count,
                                             systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    DropRecipeReportList(reports: skippedReports)
                }
            }
            if !attentionReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Needs review"), count: attentionReports.count,
                                             systemImage: "questionmark.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    DropRecipeReportList(reports: attentionReports)
                }
            }
        }
    }
}

/// Focused, snapshot-only Find in Recent surface shared by the narrow runner
/// and Settings. Opening it explicitly may load the existing history cache once;
/// editing the query or outcome only filters the in-memory snapshot.
struct DropRecipeRecentSearchView: View {
    @ObservedObject var session: DropRecipeSession
    @ObservedObject var historyStore: DropRecipeHistoryStore
    @ObservedObject private var l10n = L10n.shared
    let compact: Bool
    let onStaged: () -> Void
    /// Parent surfaces (the Recent batch cards) ask this view to open scoped
    /// to one proven job by writing a batch id here; the view consumes it.
    let jobScopeRequest: Binding<UUID?>
    /// Exact expanded-batch request to review that batch's durable successful
    /// outputs in the explicit Basket selection panel. Consumed once.
    let basketReviewRequest: Binding<UUID?>

    @State private var isOpen = false
    @State private var query = ""
    @State private var filter = DropRecipeRecentSearchFilter.all
    @State private var searchSnapshot: DropRecipeRecentSearchSnapshot?
    @State private var indexedBatches: [DropRecipeBatchRecord] = []
    @State private var indexGeneration = 0
    // Ordered intentionally: this array is the publication order. Membership
    // is by durable batch/report identity, so narrowing or broadening the query
    // never loses selections made in another visible group.
    @State private var selectedOutputs: [DropRecipeRecentOutputSelection]
    @State private var basketAdditionInProgress = false
    @State private var signetCaptureTask: Task<Void, Never>?
    @State private var basketFeedback: BasketVerifiedOutputAdditionReport?
    @State private var selectedDestinationSlot = -1
    @State private var explicitDestinationTopology: BasketSlotTopology?
    @State private var destinationContext: BasketVerifiedOutputDestinationContext?
    @State private var receiptRequest: DropRecipeReceiptRequest?
    /// Deliberate "View job results" scope: the proven job members pinned at
    /// open time. Nil means the ordinary whole-archive search.
    @State private var jobScope: DropRecipeJobResultsScope?
    /// One-shot message shown after the scope was invalidated by an archive
    /// change; cleared on the next scope change or close.
    @State private var jobScopeNotice: String?
    @FocusState private var searchFocused: Bool

    init(session: DropRecipeSession, historyStore: DropRecipeHistoryStore? = nil,
         compact: Bool = false, initiallyOpen: Bool = false,
         initialQuery: String = "", initialFilter: DropRecipeRecentSearchFilter = .all,
         initialSelectedOutputs: [DropRecipeRecentOutputSelection] = [],
         initialBasketFeedback: BasketVerifiedOutputAdditionReport? = nil,
         initialJobScope: DropRecipeJobResultsScope? = nil,
         jobScopeRequest: Binding<UUID?> = .constant(nil),
         basketReviewRequest: Binding<UUID?> = .constant(nil),
         onStaged: @escaping () -> Void = {}) {
        self.session = session
        self.historyStore = historyStore ?? session.historyStore
        self.compact = compact
        self.onStaged = onStaged
        self.jobScopeRequest = jobScopeRequest
        self.basketReviewRequest = basketReviewRequest
        self._isOpen = State(initialValue: initiallyOpen)
        self._query = State(initialValue: initialQuery)
        self._filter = State(initialValue: initialFilter)
        self._selectedOutputs = State(initialValue: initialSelectedOutputs)
        self._basketFeedback = State(initialValue: initialBasketFeedback)
        self._jobScope = State(initialValue: initialJobScope)
    }

    /// The batches the current search covers: proven job members while a job
    /// scope is open, otherwise the whole loaded archive.
    private var scopedBatches: [DropRecipeBatchRecord] {
        jobScope?.members ?? historyStore.batches
    }

    private var results: DropRecipeRecentSearchResults {
        if let searchSnapshot, indexedBatches == scopedBatches {
            if jobScope != nil && !hasQuery {
                return searchSnapshot.browse(filter: filter)
            }
            return searchSnapshot.search(query: query, filter: filter)
        }
        return DropRecipeRecentSearchResults(
            groups: [], totalMatchCount: 0, shownMatchCount: 0,
            hasLegacyOmissionsInMatches: false,
            hasLegacyOmissionsInSnapshot: scopedBatches.contains(where: DropRecipeRecentSearch.hasLegacyOmissions)
        )
    }

    private var searchIndexReady: Bool {
        searchSnapshot != nil && indexedBatches == scopedBatches
    }

    private var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var recoveryActionsReady: Bool {
        session.draftState != nil && session.transferInspection != nil
            && !session.hasUnresolvedTransfer && session.draftState != .unreadable
    }

    private var accentColor: Color { Color(nsColor: .systemGreen) }
    private var warningColor: Color { Color(nsColor: .systemOrange) }

    var body: some View {
        let searchResults = results
        Group {
        if !isOpen {
            DropRecipeWorkflowCard {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 30, height: 30)
                        .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(L10n.s("Find in Recent"))
                                .font(.system(size: 12.5, weight: .semibold))
                            if historyStore.isLoaded, !historyStore.batches.isEmpty {
                                TagPill(text: String(historyStore.batches.count), tint: accentColor)
                            }
                        }
                        Text(L10n.s("Search retained original and output names without checking files."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Button(L10n.s("Find")) { open() }
                        .buttonStyle(.borderedProminent)
                        .tint(accentColor)
                        .controlSize(.small)
                        .keyboardShortcut("f", modifiers: .command)
                        .accessibilityLabel(L10n.s("Find in Recent"))
                }
                .padding(12)
            }
        } else {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .frame(width: 28, height: 28)
                            .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.s("Find in Recent"))
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(L10n.s("Names are search clues only. Reveal and recovery actions check the real files again."))
                                .font(.system(size: 10))
                                .foregroundStyle(Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button(L10n.s("Back to Recent")) { close() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .keyboardShortcut(.escape, modifiers: [])
                    }

                    if let jobScope {
                        jobScopeHeader(jobScope)
                        jobScopeRemainder(jobScope)
                    }

                    HStack(spacing: 8) {
                        TextField(L10n.s("Original or output name"), text: $query)
                            .textFieldStyle(.roundedBorder)
                            .focused($searchFocused)
                            .accessibilityLabel(L10n.s("Find in Recent"))
                        Picker(L10n.s("Outcome"), selection: $filter) {
                            ForEach(DropRecipeRecentSearchFilter.allCases, id: \.self) { item in
                                Text(filterTitle(item)).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: compact ? 112 : 140)
                        .accessibilityLabel(L10n.s("Outcome"))
                    }

                    if let resultCount = resultCountSummary(searchResults) {
                        HStack(spacing: 6) {
                            Text(resultCount)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                            if searchResults.omittedMatchCount > 0 {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(warningColor)
                                    .accessibilityLabel(L10n.s("More matches are hidden"))
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }

                    if session.hasUnresolvedTransfer {
                        Text(L10n.s("An interrupted saved part needs review before retry or remaining-file previews."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if session.draftState == .unreadable {
                        Text(L10n.s("The saved remainder could not be read. Retry and remaining-file previews are unavailable."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !historyStore.isLoaded {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Loading recent batches…"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondary)
                        }
                    } else if historyStore.isEditing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Updating recent batches… Results follow the latest finished write."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    if !selectedOutputs.isEmpty || basketFeedback != nil {
                        basketSelectionPanel
                    }

                    if let jobScopeNotice {
                        Text(jobScopeNotice)
                            .font(.system(size: 10.5))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if historyStore.isLoaded && !searchIndexReady {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Preparing the in-memory search index…"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondary)
                        }
                    } else if !hasQuery && jobScope == nil {
                        emptyState(
                            L10n.s("Type a retained original or output name to search Recent."),
                            legacyNote: searchResults.hasLegacyOmissionsInSnapshot
                        )
                    } else if searchResults.groups.isEmpty {
                        emptyState(
                            jobScope != nil && !hasQuery
                                ? L10n.s("This job has no retained file rows to show.")
                                : L10n.s("No retained files match this search. Try another name or outcome."),
                            legacyNote: searchResults.hasLegacyOmissionsInSnapshot
                        )
                    } else {
                        if searchResults.omittedMatchCount > 0 {
                            Text(L10n.f("Showing the first %lld of %lld matches. Narrow the search or outcome to see the rest.",
                                        searchResults.shownMatchCount, searchResults.totalMatchCount))
                                .font(.system(size: 10.5))
                                .foregroundStyle(warningColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(searchResults.groups) { group in
                                searchGroup(group)
                            }
                        }
                        if searchResults.hasLegacyOmissionsInMatches {
                            Text(L10n.s("Some matching batches are incomplete. Files omitted by older records cannot be found or recovered here."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(warningColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .task(id: isOpen) {
                guard isOpen else { return }
                await session.ensureDraftLoaded()
                await historyStore.ensureLoaded()
                if indexedBatches != scopedBatches {
                    await rebuildSearchIndex(for: scopedBatches)
                }
            }
            .onChange(of: historyStore.batches) { _, batches in
                guard isOpen else { return }
                // A job scope survives unrelated archive appends but never a
                // changed job: root gone, membership moved, or any member
                // record rewritten clears the scoped selection with a notice.
                var target = batches
                if let scope = jobScope {
                    if scope.resolve(in: batches) != nil {
                        target = scope.members
                    } else {
                        jobScope = nil
                        selectedOutputs = []
                        basketFeedback = nil
                        jobScopeNotice = L10n.s("This job's history changed or a part was removed. The scoped selection was cleared.")
                    }
                }
                Task { await rebuildSearchIndex(for: target) }
            }
            .onChange(of: jobScope) { _, scope in
                guard isOpen else { return }
                Task { await rebuildSearchIndex(for: scope?.members ?? historyStore.batches) }
            }
            .onChange(of: jobScopeRequest.wrappedValue) { _, batchID in
                guard let batchID else { return }
                openJobScope(batchID: batchID)
                jobScopeRequest.wrappedValue = nil
            }
            .task { consumeBasketReviewRequest() }
            .onChange(of: basketReviewRequest.wrappedValue) { _, _ in
                consumeBasketReviewRequest()
            }
        }
        }
        .sheet(item: $receiptRequest) { request in
            DropRecipeReceiptPreviewView(historyStore: historyStore, request: request)
        }
    }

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
    private func consumeBasketReviewRequest() {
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

    private func open() {
        isOpen = true
        searchFocused = true
    }

    private func close() {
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
    private func openJobScope(batchID: UUID) {
        guard let batch = historyStore.batches.first(where: { $0.id == batchID }),
              let scope = DropRecipeJobResultsScope.open(for: batch, in: historyStore.batches) else { return }
        applyJobScope(scope)
    }

    private func applyJobScope(_ scope: DropRecipeJobResultsScope) {
        jobScope = scope
        jobScopeNotice = nil
        selectedOutputs = []
        basketFeedback = nil
        isOpen = true
        searchFocused = true
    }

    /// Leaves the job scope for the ordinary whole-archive search. Selections
    /// made inside the scope are dropped with it — they were scoped clues.
    private func exitJobScope() {
        jobScope = nil
        jobScopeNotice = nil
        selectedOutputs = []
        basketFeedback = nil
    }

    private func resultCountSummary(_ searchResults: DropRecipeRecentSearchResults) -> String? {
        guard hasQuery || jobScope != nil else { return nil }
        if searchResults.omittedMatchCount > 0 {
            return L10n.f("%lld of %lld matches shown", searchResults.shownMatchCount, searchResults.totalMatchCount)
        }
        if searchResults.totalMatchCount == 1 { return L10n.s("1 match") }
        return L10n.f("%lld matches", searchResults.totalMatchCount)
    }

    private func rebuildSearchIndex(for batches: [DropRecipeBatchRecord]) async {
        indexGeneration += 1
        let generation = indexGeneration
        let built = await Task.detached(priority: .userInitiated) {
            DropRecipeRecentSearchSnapshot(batches: batches)
        }.value
        // Publish only while the built set is still the wanted one: the whole
        // archive normally, or the pinned job members while a scope is open.
        guard generation == indexGeneration, batches == scopedBatches else { return }
        indexedBatches = batches
        searchSnapshot = built
    }

    private func emptyState(_ message: String, legacyNote: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.s("Search stays in memory. Files are checked only when you choose Reveal, retry, remaining files, or Check files now."))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if legacyNote {
                    Text(L10n.s("Some older records are incomplete. Files they omitted cannot be found or recovered here."))
                        .font(.system(size: 10))
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    /// The deliberate job-results scope header: aggregate counts, explicit
    /// part boundaries, and the honest limits of the linkage. Pure archive
    /// data only — opening or typing here never touches the filesystem.
    private func jobScopeHeader(_ scope: DropRecipeJobResultsScope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "square.on.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(L10n.s("Job results"))
                    .font(.system(size: 11.5, weight: .semibold))
                TagPill(text: scope.isComplete ? L10n.s("Complete") : L10n.s("Incomplete"),
                        tint: scope.isComplete ? accentColor : warningColor)
                Spacer(minLength: 4)
                Button(L10n.s("Show all batches")) { exitJobScope() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Text(jobScopeSummary(scope))
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 31)
            ForEach(scope.members, id: \.id) { member in
                HStack(spacing: 6) {
                    if let label = scope.partLabel(for: member) {
                        if let total = label.total {
                            Text(L10n.f("Part %lld of %lld", label.index, total))
                                .font(.system(size: 10, weight: .semibold))
                        } else {
                            Text(L10n.f("Part %lld", label.index))
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    if member.isInterrupted {
                        TagPill(text: L10n.s("Interrupted"), tint: warningColor)
                    }
                    Spacer(minLength: 4)
                    Text(groupContext(member))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.leading, 31)
            }
            if let missing = scope.missingPartIndices {
                ForEach(missing, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text(L10n.f("Part %lld", index))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                        TagPill(text: L10n.s("Missing"), tint: warningColor)
                        Spacer(minLength: 4)
                    }
                }
            }
            if !scope.coverageProven {
                Text(L10n.s("This job's approved parts aren't all accounted for in history."))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.s("Only batches proven to belong to this job are shown. Older records without job links remain separate."))
                .font(.system(size: 10))
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// The scoped saved-remainder handoff: only a durable draft or explicitly
    /// recoverable transfer whose persisted jobID proves membership in THIS
    /// job is offered. Everything else reports why honestly — still checking,
    /// none saved, unproven, or another job — and staging still goes through
    /// the existing draft/transfer preview, which requires a separate
    /// explicit confirm before anything runs.
    private func jobScopeRemainder(_ scope: DropRecipeJobResultsScope) -> some View {
        let handoff = session.jobRemainderHandoff(rootID: scope.rootID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(L10n.s("Saved remainder"))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            if handoff.records.isEmpty {
                Text(jobRemainderUnavailableText(handoff.unavailable))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(handoff.records.enumerated()), id: \.offset) { _, record in
                    jobRemainderRecord(record)
                }
                if !handoff.records.contains(where: { jobRemainderCanOpen($0) }) {
                    Text(L10n.s("Finish or clear the open preview or running job before reviewing the saved remainder."))
                        .font(.system(size: 10))
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func jobRemainderRecord(_ record: DropRecipeSession.JobRemainderRecord) -> some View {
        var alreadyStaged = false
        var overlapsDraft = false
        switch record {
        case .draft(let draft):
            alreadyStaged = session.stagedBatch?.origin.draft == draft
        case .transfer(let transfer, let overlaps):
            alreadyStaged = session.stagedBatch?.origin.transfer == transfer
            overlapsDraft = overlaps
        }
        return VStack(alignment: .leading, spacing: 4) {
            if let recipe = record.recipe {
                Text(L10n.f("Pending files: %lld · %@", record.pendingCount, recipe.name))
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let path = recipe.destinationPath {
                    Label(path, systemImage: "folder")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            if overlapsDraft {
                Text(L10n.s("The same files are also still in the saved draft."))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if alreadyStaged {
                Text(L10n.s("This remainder is already staged for review."))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button(L10n.s("Review saved remainder")) { reviewJobRemainder(record) }
                        .buttonStyle(.borderedProminent)
                        .tint(accentColor)
                        .controlSize(.small)
                        .disabled(!jobRemainderCanOpen(record))
                    Text(L10n.s("Reviewing checks the originals and destination. Nothing runs until you confirm."))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func jobRemainderCanOpen(_ record: DropRecipeSession.JobRemainderRecord) -> Bool {
        switch record {
        case .draft: return session.canOpenDraft
        case .transfer: return session.canOpenTransfer
        }
    }

    private func reviewJobRemainder(_ record: DropRecipeSession.JobRemainderRecord) {
        switch record {
        case .draft(let draft): Task { await session.openDraft(draft) }
        case .transfer(let transfer, _): Task { await session.openTransfer(transfer) }
        }
    }

    private func jobRemainderUnavailableText(
        _ unavailable: DropRecipeSession.JobRemainderHandoff.Unavailable?
    ) -> String {
        guard let unavailable else { return L10n.s("This job has no saved remainder.") }
        switch unavailable {
        case .checking:
            return L10n.s("Checking the saved remainder…")
        case .unproven:
            return L10n.s("The saved remainder can't be proven to belong to this job.")
        case .otherJob:
            return L10n.s("The saved remainder belongs to a different job.")
        case .none:
            return L10n.s("This job has no saved remainder.")
        }
    }

    /// Aggregate job counts for the scope header — the same numbers the job
    /// receipt reports, including the honest unknown/left-unapproved states.
    private func jobScopeSummary(_ scope: DropRecipeJobResultsScope) -> String {
        let counts = scope.counts
        var summary = L10n.f("%lld saved · %lld failed · %lld skipped",
                             counts.completed, counts.failed, counts.skipped)
        if counts.cancelled > 0 { summary += L10n.f(" · %lld cancelled", counts.cancelled) }
        if counts.notRun > 0 { summary += L10n.f(" · %lld not run", counts.notRun) }
        if counts.unconfirmed > 0 { summary += L10n.f(" · %lld unconfirmed", counts.unconfirmed) }
        if let unapproved = counts.unapprovedReady, unapproved > 0 {
            summary += L10n.f(" · %lld left unapproved", unapproved)
        }
        return summary
    }

    private func rowReceiptRequest(batch: DropRecipeBatchRecord,
                                   report: DropRecipeItemReport) -> DropRecipeReceiptRequest {
        let focus = DropRecipeReceiptRowFocus(batchID: batch.id, reportID: report.id)
        let members: [DropRecipeBatchRecord]?
        if let jobScope, jobScope.members.contains(where: { $0.id == batch.id }) {
            members = jobScope.members
        } else {
            members = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches)
        }
        if let members, let root = members.first {
            return .job(root: root, members: Array(members.dropFirst()),
                        revision: historyStore.archiveRevision, focusing: focus)
        }
        return .archive(batch, revision: historyStore.archiveRevision, focusing: report.id)
    }

    private func searchGroup(_ group: DropRecipeRecentSearchGroup) -> some View {
        let jobMembers = jobScope == nil
            ? DropRecipeJobReceipt.members(for: group.batch, in: historyStore.batches) : nil
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(group.batch.recipe.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(group.batch.recipe.name)
                        TagPill(text: searchBatchStatusLabel(group.batch),
                                tint: searchBatchStatusTint(group.batch))
                        if let scope = jobScope, let label = scope.partLabel(for: group.batch) {
                            TagPill(
                                text: label.total.map { L10n.f("Part %lld of %lld", label.index, $0) }
                                    ?? L10n.f("Part %lld", label.index),
                                tint: accentColor)
                        }
                    }
                    Text(group.batch.finishedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondary)
                    Text(groupContext(group.batch))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Menu {
                    Button(L10n.s("Receipt…")) {
                        receiptRequest = .archive(group.batch, revision: historyStore.archiveRevision)
                    }
                    if let jobMembers {
                        Button(L10n.s("Job receipt…")) {
                            receiptRequest = .job(root: jobMembers[0], members: Array(jobMembers.dropFirst()),
                                                  revision: historyStore.archiveRevision)
                        }
                        Button(L10n.s("View job results")) {
                            applyJobScope(DropRecipeJobResultsScope(rootID: jobMembers[0].id, members: jobMembers))
                        }
                    }
                    if let remainder = session.recentRemainderHandoff(for: group.batch, in: historyStore.batches),
                       let record = remainder.records.first {
                        Button(L10n.s("Review saved remainder")) { reviewJobRemainder(record) }
                            .disabled(!jobRemainderCanOpen(record))
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.s("Batch actions"))
                .help(L10n.s("Batch actions"))
            }
            if group.batch.unknownReportCount > 0 || group.batch.mayBeLegacyTruncated {
                Text(group.batch.unknownReportCount > 0
                     ? L10n.f("Only %lld of %lld files are recorded. Unrecorded files are not available for recovery.",
                              group.batch.reports.count, group.batch.inputCount ?? group.batch.reports.count)
                     : L10n.f("This older record may be incomplete. History previously kept at most %lld files.",
                              DropRecipeHistoryStore.maxReportsPerBatch))
                    .font(.system(size: 10))
                    .foregroundStyle(warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.matches) { match in
                    searchMatchRow(match, batch: group.batch)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.055), lineWidth: 1)
        )
    }

    private func searchBatchStatusLabel(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted { return L10n.s("Interrupted") }
        if batch.wasCancelled { return L10n.s("Cancelled") }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return L10n.s("Failed") }
        if batch.failedCount > 0 { return L10n.s("Needs review") }
        return L10n.s("Completed")
    }

    private func searchBatchStatusTint(_ batch: DropRecipeBatchRecord) -> Color {
        if batch.isInterrupted || batch.wasCancelled { return warningColor }
        if batch.failedCount > 0 { return batch.succeededCount == 0 ? .red : warningColor }
        return accentColor
    }

    private func searchMatchRow(_ match: DropRecipeRecentSearchMatch, batch: DropRecipeBatchRecord) -> some View {
        let report = match.report
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if match.outcome == .completed {
                    Button {
                        toggleOutputSelection(batch: batch, report: report)
                    } label: {
                        Image(systemName: selectionContains(batchID: batch.id, reportID: report.id)
                              ? "checkmark.square.fill" : (report.outputIdentity == nil ? "circle.slash" : "square"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selectionContains(batchID: batch.id, reportID: report.id) ? accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(basketAdditionInProgress || report.outputIdentity == nil)
                    .accessibilityLabel(selectionContains(batchID: batch.id, reportID: report.id)
                                        ? L10n.f("Remove output %@ from Basket selection", basketOutputDisplayName(report))
                                        : L10n.f("Select output %@ for Basket", basketOutputDisplayName(report)))
                    .accessibilityHint(report.outputIdentity == nil
                                       ? L10n.s("This older row has no durable output identity.")
                                       : L10n.s("The file is checked again before entering Basket."))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                }
                Image(systemName: outcomeSymbol(match.outcome))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(outcomeTint(match.outcome))
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(report.sourceName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                            .help(report.sourceName)
                        Spacer(minLength: 4)
                        TagPill(text: outcomeTitle(match.outcome), tint: outcomeTint(match.outcome),
                                icon: outcomeSymbol(match.outcome))
                        if compact {
                            Button {
                                receiptRequest = rowReceiptRequest(batch: batch, report: report)
                            } label: {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .fixedSize()
                            .help(L10n.s("Open the receipt with this file row focused"))
                            .accessibilityLabel(L10n.f("Receipt for %@", report.sourceName))
                            .accessibilityHint(L10n.s("Opens the receipt with this file row focused."))
                        } else {
                            Button(L10n.s("Receipt…")) {
                                receiptRequest = rowReceiptRequest(batch: batch, report: report)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .fixedSize()
                            .help(L10n.s("Open the receipt with this file row focused"))
                            .accessibilityLabel(L10n.f("Receipt for %@", report.sourceName))
                            .accessibilityHint(L10n.s("Opens the receipt with this file row focused."))
                        }
                    }
                    if let outputName = match.outputName {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Color.secondary)
                            Text(outputName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(match.matchedOutput ? accentColor : Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(outputName)
                        }
                    }
                    Text(rowContext(batch: batch, report: report))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rowContext(batch: batch, report: report))
                }
            }

            switch match.outcome {
            case .completed:
                HStack(spacing: 8) {
                    Button(L10n.s("Reveal")) {
                        _ = session.revealOutput(in: batch, reportID: report.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .controlSize(.small)
                    .disabled(historyStore.isEditing)
                    Text(L10n.s("Revalidated before opening"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.leading, compact ? 22 : 28)
            case .failed:
                Button(L10n.s("Preview Retry")) {
                    let outcome = session.prepareRetryFailed(for: batch, reportID: report.id)
                    if case .staged = outcome {
                        close()
                        onStaged()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                .padding(.leading, compact ? 22 : 28)
            case .pending:
                Button(L10n.s("Preview Remaining")) {
                    let outcome = session.prepareRunRemaining(for: batch, reportID: report.id)
                    if case .staged = outcome {
                        close()
                        onStaged()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                .padding(.leading, compact ? 22 : 28)
            case .unconfirmed:
                Text(L10n.s("Stopped before a durable receipt. Kept separate; never revealed or retried as saved."))
                    .font(.system(size: 9.5))
                    .foregroundStyle(warningColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, compact ? 22 : 28)
            case .skipped, .cancelled:
                EmptyView()
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }

    private func rowContext(batch: DropRecipeBatchRecord, report: DropRecipeItemReport) -> String {
        var pieces: [String] = []
        if let part = partContext(for: batch) {
            pieces.append(part)
        } else {
            pieces.append(batch.finishedAt.formatted(date: .omitted, time: .shortened))
        }
        let sourceParent = report.sourceURL.deletingLastPathComponent().lastPathComponent
        if !sourceParent.isEmpty { pieces.append(sourceParent) }
        if case .succeeded(let outputURL, _, _) = report.status {
            let outputParent = outputURL.deletingLastPathComponent().lastPathComponent
            if !outputParent.isEmpty { pieces.append("→ \(outputParent)") }
        }
        return pieces.joined(separator: " · ")
    }

    private func partContext(for batch: DropRecipeBatchRecord) -> String? {
        if let scope = jobScope, let label = scope.partLabel(for: batch) {
            if let total = label.total { return L10n.f("Part %lld of %lld", label.index, total) }
            return L10n.f("Part %lld", label.index)
        }
        guard let members = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches),
              members.count > 1 else { return nil }
        let approved = batch.jobPartIndex ?? (batch.jobID == nil ? 1 : nil)
        let index = approved ?? ((members.firstIndex(where: { $0.id == batch.id }) ?? 0) + 1)
        if DropRecipeJobReceipt.coverageProven(members),
           let total = members.dropFirst().compactMap(\.jobPartIndex).max() {
            return L10n.f("Part %lld of %lld", index, total)
        }
        return L10n.f("Part %lld", index)
    }

    private var basketSelectionPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectionSummary)
                        .font(.system(size: 11.5, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Only completed rows can be selected. Files are checked again at the moment they enter Basket."))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            if !selectedOutputs.isEmpty {
                Text(L10n.f("Selected outputs: %@", selectionSummaryNames))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(selectionSummaryNames)
                    .padding(.leading, 32)
            }
            Divider().opacity(0.25)
            HStack(alignment: .center, spacing: 8) {
                Text(L10n.s("Choose Basket destination"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Picker(L10n.s("Choose Basket destination"), selection: destinationBinding) {
                    Text(defaultDestinationTitle).tag(-1)
                    ForEach(destinationContext?.topology.availableSlots ?? [0], id: \.self) { slot in
                        Text(BasketSlots.label(forSlot: slot)).tag(slot)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel(L10n.s("Choose Basket destination"))
            }
            .onAppear {
                refreshDestinationContext()
                captureOutputSignets()
            }
            HStack(spacing: 8) {
                Button(L10n.s("Add verified outputs to Basket")) { addSelectedOutputsToBasket() }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .controlSize(.small)
                    .disabled(selectedOutputs.isEmpty || basketAdditionInProgress)
                    .accessibilityLabel(L10n.s("Add verified outputs to Basket"))
                if basketAdditionInProgress {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(L10n.s("Adding verified outputs to Basket"))
                }
                Spacer(minLength: 0)
            }
            if let basketFeedback {
                VStack(alignment: .leading, spacing: 4) {
                    if basketFeedback.destinationRequiresReselection {
                        Text(L10n.s("Destination unavailable. Choose a Basket again."))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if basketFeedback.slot >= 0 {
                        Text(L10n.f("Destination: %@", BasketSlots.label(forSlot: basketFeedback.slot)))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.secondary)
                    }
                    Text(basketFeedbackSummary(basketFeedback))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(basketFeedback.missingCount == 0 && basketFeedback.changedCount == 0
                                         && !basketFeedback.destinationRequiresReselection
                                         ? accentColor : warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(basketFeedbackSummary(basketFeedback))
                    if basketFeedback.changedCount > 0 {
                        Text(L10n.s("Changed files were not copied. Review them again to park their current contents."))
                            .font(.system(size: 9.5))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(basketFeedback.duplicateLocations) { location in
                        Text(L10n.f("%@ already in %@", duplicateName(for: location.reportID), BasketSlots.label(forSlot: location.slot)))
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
        )
    }

    private var selectionSummary: String {
        let count = selectedOutputs.count
        if count == 1 { return L10n.s("1 output selected") }
        return L10n.f("%lld outputs selected", count)
    }

    private func basketFeedbackSummary(_ report: BasketVerifiedOutputAdditionReport) -> String {
        [
            L10n.f("%lld added", report.addedCount),
            L10n.f("%lld already present", report.alreadyPresentCount),
            L10n.f("%lld missing", report.missingCount),
            L10n.f("%lld changed", report.changedCount)
        ].joined(separator: " · ")
    }

    private var selectionSummaryNames: String {
        let urls = selectedOutputs.map { selection -> URL? in
            guard case .succeeded(let url, _, _) = selection.report.status else { return nil }
            return url
        }
        let baseCounts = Dictionary(grouping: urls.compactMap { $0?.lastPathComponent }, by: { $0 })
            .mapValues(\.count)
        return selectedOutputs.map { selection in
            guard case .succeeded(let url, _, _) = selection.report.status else { return selection.report.sourceName }
            let base = url.lastPathComponent
            guard (baseCounts[base] ?? 0) > 1 else { return base }
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? base : "\(parent)/\(base)"
        }.joined(separator: " · ")
    }

    private var destinationBinding: Binding<Int> {
        Binding(
            get: { selectedDestinationSlot },
            set: { newValue in
                selectedDestinationSlot = newValue
                explicitDestinationTopology = newValue >= 0
                    ? BasketSlotTopology.current(defaults: session.store.defaultsDomain)
                    : nil
                basketFeedback = nil
            }
        )
    }

    private var defaultDestinationTitle: String {
        guard let destinationContext, destinationContext.automaticSlot >= 0 else {
            return L10n.s("Default")
        }
        return L10n.f("Default · %@", BasketSlots.label(forSlot: destinationContext.automaticSlot))
    }

    private func refreshDestinationContext() {
        destinationContext = BasketDelivery.destinationContext(defaults: session.store.defaultsDomain)
    }

    private func duplicateName(for reportID: UUID) -> String {
        guard let selection = selectedOutputs.first(where: { $0.reportID == reportID }),
              case .succeeded(let url, _, _) = selection.report.status else {
            return L10n.s("Selected output")
        }
        return url.lastPathComponent
    }

    private func basketOutputDisplayName(_ report: DropRecipeItemReport) -> String {
        guard case .succeeded(let url, _, _) = report.status else { return report.sourceName }
        return url.lastPathComponent
    }

    private func selectionContains(batchID: UUID, reportID: UUID) -> Bool {
        selectedOutputs.contains { $0.batchID == batchID && $0.reportID == reportID }
    }

    /// Off-main capture of bounded content evidence for every reviewed row
    /// that lacks it. Fired from the review surface whenever the deliberate
    /// selection changes — never from idle, menu or search traffic. The
    /// approval action awaits the in-flight capture so even the fastest click
    /// publishes only evidence gathered while the review was on screen.
    private func captureOutputSignets() {
        guard selectedOutputs.contains(where: { $0.signet == nil }) else { return }
        signetCaptureTask?.cancel()
        // Marking is synchronous and free of I/O: every row visible in this
        // review requires evidence from this moment, even if the bounded
        // capture is cancelled, loses the race with a rapid re-review, or the
        // file is unreadable exactly while it runs.
        selectedOutputs = selectedOutputs.map { $0.requiringEvidence() }
        let pending = selectedOutputs
        signetCaptureTask = Task {
            let captured = await Task.detached(priority: .userInitiated) {
                pending.map { $0.withCapturedSignet() }
            }.value
            guard !Task.isCancelled else { return }
            let byID = Dictionary(uniqueKeysWithValues: captured.map { ($0.reportID, $0) })
            selectedOutputs = selectedOutputs.map { byID[$0.reportID] ?? $0 }
        }
    }

    private func toggleOutputSelection(batch: DropRecipeBatchRecord, report: DropRecipeItemReport) {
        if let index = selectedOutputs.firstIndex(where: { $0.batchID == batch.id && $0.reportID == report.id }) {
            selectedOutputs.remove(at: index)
        } else {
            selectedOutputs.append(DropRecipeRecentOutputSelection(
                batch: batch, report: report, archiveRevision: historyStore.archiveRevision
            ))
        }
        basketFeedback = nil
        refreshDestinationContext()
        captureOutputSignets()
    }

    private func addSelectedOutputsToBasket() {
        guard !basketAdditionInProgress, !selectedOutputs.isEmpty else { return }
        basketAdditionInProgress = true
        basketFeedback = nil
        let defaults = session.store.defaultsDomain
        let history = historyStore
        let destination: BasketVerifiedOutputDestination
        if selectedDestinationSlot >= 0, let explicitDestinationTopology {
            destination = .slot(selectedDestinationSlot, topology: explicitDestinationTopology)
        } else {
            destination = .automatic
        }
        Task {
            // A click that outran the off-main capture still waits for the
            // evidence gathered from this review instead of publishing
            // unexamined content.
            await signetCaptureTask?.value
            let report = await BasketDelivery.addVerifiedOutputs(
                selections: selectedOutputs,
                historyStore: history,
                destination: destination,
                defaults: defaults
            )
            basketFeedback = report
            basketAdditionInProgress = false
        }
    }

    private func groupContext(_ batch: DropRecipeBatchRecord) -> String {
        var text = L10n.f("%lld saved · %lld failed · %lld skipped",
                          batch.succeededCount, batch.failedCount, batch.skippedCount)
        if batch.notAttemptedCount > 0 { text += L10n.f(" · %lld not run", batch.notAttemptedCount) }
        if batch.unconfirmedCount > 0 { text += L10n.f(" · %lld unconfirmed", batch.unconfirmedCount) }
        return text
    }

    private func filterTitle(_ filter: DropRecipeRecentSearchFilter) -> String {
        switch filter {
        case .all: return L10n.s("All")
        case .completed: return L10n.s("Completed")
        case .failed: return L10n.s("Failed")
        case .unconfirmed: return L10n.s("Unconfirmed")
        case .pending: return L10n.s("Pending")
        }
    }

    private func outcomeTitle(_ outcome: DropRecipeRecentSearchOutcome) -> String {
        switch outcome {
        case .completed: return L10n.s("Completed")
        case .failed: return L10n.s("Failed")
        case .unconfirmed: return L10n.s("Unconfirmed")
        case .pending: return L10n.s("Pending")
        case .skipped: return L10n.s("Skipped")
        case .cancelled: return L10n.s("Cancelled")
        }
    }

    private func outcomeSymbol(_ outcome: DropRecipeRecentSearchOutcome) -> String {
        switch outcome {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .unconfirmed: return "questionmark.circle.fill"
        case .pending: return "clock"
        case .skipped: return "minus.circle.fill"
        case .cancelled: return "stop.circle"
        }
    }

    private func outcomeTint(_ outcome: DropRecipeRecentSearchOutcome) -> Color {
        switch outcome {
        case .completed: return accentColor
        case .failed: return .red
        case .unconfirmed, .pending, .skipped, .cancelled: return warningColor
        }
    }
}

/// Shared per-file outcome list reused by `DropRecipeSummaryCard` and expanded
/// Recent Batches cards. Optional `liveSnapshot` adds live Missing / Replaced
/// badges without ever silently rebinding impostors.
struct DropRecipeReportList: View {
    let reports: [DropRecipeItemReport]
    var liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot? = nil

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(reports) { report in
                row(report)
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func row(_ report: DropRecipeItemReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch report.status {
            case .succeeded(let url, let w, let h):
                let outputStatus = liveSnapshot?.outputStatuses[report.id]
                statusIcon(outputStatus == .missing || outputStatus == .replaced
                           ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                           tint: outputStatus == .missing || outputStatus == .replaced ? DroppyUI.amber : DroppyUI.mint)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(url.lastPathComponent, tint: Color.primary)
                    Text(url.deletingLastPathComponent().lastPathComponent)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(url.deletingLastPathComponent().path)
                }
                Spacer(minLength: 4)
                if outputStatus == .missing {
                    TagPill(text: L10n.s("Missing"), tint: DroppyUI.amber)
                } else if outputStatus == .replaced {
                    TagPill(text: L10n.s("Replaced"), tint: .red)
                } else {
                    Text(L10n.f("%lld \u{00D7} %lld", w, h))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                }
            case .failed(let reason):
                let sourceStatus = liveSnapshot?.failedSourceStatuses[report.id]
                statusIcon("xmark.circle.fill", tint: .red)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(report.sourceName, tint: Color.primary)
                    Text(reason)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if sourceStatus == .missing {
                    TagPill(text: L10n.s("Source missing"), tint: DroppyUI.amber)
                } else if sourceStatus == .replaced {
                    TagPill(text: L10n.s("Source replaced"), tint: .red)
                }
            case .skipped(let reason):
                statusIcon("minus.circle.fill", tint: DroppyUI.amber)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(report.sourceName, tint: Color.primary)
                    Text(reason)
                        .font(.system(size: 9.5))
                        .foregroundStyle(DroppyUI.amber)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            case .cancelled:
                statusIcon("stop.circle", tint: Color.secondary)
                nameText(report.sourceName, tint: Color.secondary)
                Spacer(minLength: 4)
                Text(L10n.s("Cancelled"))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
            case .notAttempted:
                let sourceStatus = liveSnapshot?.notAttemptedSourceStatuses[report.id]
                statusIcon("clock", tint: Color.secondary)
                nameText(report.sourceName, tint: Color.primary)
                Spacer(minLength: 4)
                if sourceStatus == .missing {
                    TagPill(text: L10n.s("Source missing"), tint: DroppyUI.amber)
                } else if sourceStatus == .replaced {
                    TagPill(text: L10n.s("Source replaced"), tint: .red)
                } else {
                    Text(L10n.s("Not run"))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                }
            case .unconfirmed, .inProgress:
                statusIcon("questionmark.circle.fill", tint: DroppyUI.amber)
                nameText(report.sourceName, tint: Color.primary)
                Spacer(minLength: 4)
                TagPill(text: L10n.s("Unconfirmed"), tint: DroppyUI.amber)
            }
        }
    }

    private func statusIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private func nameText(_ name: String, tint: Color) -> some View {
        Text(name)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(name)
    }
}

/// Drop Recipes editor and runner embedded in Settings → Converter. Reuses
/// `SSection`, `SCard`, and the single app-owned `DropRecipeSession`.
struct DropRecipesSection: View {
    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @State private var isDropTargeted = false
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @State private var receiptRequest: DropRecipeReceiptRequest?
    @FocusState private var renameFieldFocused: Bool

    private static let edgePresets = [800, 1280, 1600, 2048]

    init(store: DropRecipeStore? = nil, session: DropRecipeSession? = nil, initialRenameDraft: String? = nil) {
        let resolvedSession = session ?? .shared
        self.store = store ?? .shared
        self.session = resolvedSession
        _isRenaming = State(initialValue: initialRenameDraft != nil)
        _renameDraft = State(initialValue: initialRenameDraft ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            savedRecipesSection
            if let recipe = session.selectedRecipe {
                editorSection(recipe)
            }
            if session.selectedRecipe != nil || session.stagedBatch != nil || session.phase != .idle {
                runSection
            }
        }
        .sheet(item: $receiptRequest) { request in
            DropRecipeReceiptPreviewView(historyStore: session.historyStore, request: request)
        }
    }

    // MARK: - Saved recipes selector & CRUD

    private var savedRecipesSection: some View {
        SSection(title: L10n.s("Drop Recipes")) {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 0) {
                    if let warning = store.loadWarning {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DroppyUI.amber)
                            Text(warning)
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    }

                    if store.recipes.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DroppyUI.mint)
                                .frame(width: 30, height: 30)
                                .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s("No saved recipes yet"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 5) {
                            Picker(L10n.s("Recipe"), selection: Binding(
                                get: { store.selectedID ?? store.recipes.first?.id },
                                set: {
                                    isRenaming = false
                                    session.selectRecipe($0)
                                }
                            )) {
                                ForEach(store.recipes) { recipe in
                                    Text(recipe.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .tag(Optional(recipe.id))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel(L10n.s("Selected recipe"))
                            .help(session.selectedRecipe?.name ?? "")

                            if let recipe = session.selectedRecipe {
                                Text(recipe.shortSummary)
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(recipe.shortSummary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    }

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        Button(L10n.s("New")) {
                            isRenaming = false
                            _ = session.createRecipe()
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .help(L10n.s("New Recipe"))

                        if let recipe = session.selectedRecipe {
                            Button(L10n.s("Rename")) {
                                renameDraft = recipe.name
                                isRenaming = true
                                renameFieldFocused = true
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .help(L10n.s("Rename"))
                        }

                        Spacer(minLength: 20)

                        if session.selectedRecipe != nil {
                            Button(L10n.s("Delete"), role: .destructive) {
                                isRenaming = false
                                session.deleteSelected()
                            }
                            .buttonStyle(.borderless)
                            .fixedSize()
                            .help(L10n.s("Delete"))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if isRenaming {
                        Divider().opacity(0.25)
                        HStack(spacing: 8) {
                            TextField(L10n.s("Recipe name"), text: $renameDraft)
                                .textFieldStyle(.roundedBorder)
                                .focused($renameFieldFocused)
                                .frame(minWidth: 140, maxWidth: .infinity)
                                .onSubmit { commitRename() }
                                .onExitCommand { isRenaming = false }
                                .onAppear { renameFieldFocused = true }
                                .accessibilityLabel(L10n.s("Recipe name"))
                            Button(L10n.s("Save")) { commitRename() }
                                .buttonStyle(.borderedProminent)
                                .fixedSize()
                                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button(L10n.s("Cancel")) { isRenaming = false }
                                .buttonStyle(.bordered)
                                .keyboardShortcut(.cancelAction)
                                .fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
    }

    private func commitRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.renameSelected(to: trimmed)
        isRenaming = false
    }

    // MARK: - Recipe editor

    private func editorSection(_ recipe: DropRecipe) -> some View {
        let issues = recipe.validationIssues()
        return SSection(title: L10n.s("Recipe settings")) {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 0) {
                    editorHeader(recipe: recipe, issues: issues)
                    Divider().opacity(0.25)
                    stepBlock(1, title: L10n.s("Size"),
                              subtitle: L10n.s("Scales larger images down without upscaling smaller ones.")) {
                        maxEdgeControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(2, title: L10n.s("Output format"), subtitle: nil) {
                        formatControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(3, title: L10n.s("Filename suffix"),
                              subtitle: L10n.s("Appended before the extension; never overwrites existing files.")) {
                        suffixControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(4, title: L10n.s("Destination folder"), subtitle: nil) {
                        destinationControls(recipe)
                    }
                    if !issues.isEmpty {
                        Divider().opacity(0.25)
                        issuesList(issues)
                    }
                }
            }
        }
    }

    private func editorHeader(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        HStack(alignment: .center, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(recipe.name)
                Text(recipe.shortSummary)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(recipe.shortSummary)
            }
            Spacer(minLength: 6)
            if session.phase.isRunning {
                TagPill(text: L10n.s("Active job"), tint: DroppyUI.mint)
            } else if issues.isEmpty {
                TagPill(text: L10n.s("Ready to save"), tint: DropRecipeWorkflowUI.accent)
            } else {
                TagPill(text: L10n.s("Needs a look"), tint: DroppyUI.amber)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func stepBlock<Content: View>(_ number: Int, title: String, subtitle: String?,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(number))
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(DropRecipeWorkflowUI.accent)
                .frame(width: 20, height: 20)
                .background(DropRecipeWorkflowUI.accent.opacity(0.13), in: Circle())
                .accessibilityLabel(L10n.f("Step %lld", number))
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func maxEdgeControls(_ recipe: DropRecipe) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.edgePresets, id: \.self) { px in
                Button(String(px)) {
                    session.updateSelected { $0.maxEdge = px }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(recipe.maxEdge == px ? DroppyUI.mint : nil)
                .accessibilityLabel(L10n.f("%lld px", px))
            }
            Spacer(minLength: 6)
            Stepper(value: Binding(
                get: { recipe.maxEdge },
                set: { val in session.updateSelected { $0.maxEdge = val } }
            ), in: DropRecipe.maxEdgeRange, step: 64) {
                Text(L10n.f("%lld px", recipe.maxEdge))
                    .monospacedDigit()
                    .frame(minWidth: 58, alignment: .trailing)
            }
        }
    }

    private func formatControls(_ recipe: DropRecipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker(L10n.s("Output format"), selection: Binding(
                    get: { recipe.outputFormat },
                    set: { fmt in session.updateSelected { $0.outputFormat = fmt } }
                )) {
                    ForEach(FileConverter.ImageFormat.allCases, id: \.self) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                Spacer(minLength: 6)
            }
            if recipe.outputFormat == .jpeg || recipe.outputFormat == .heic {
                HStack(spacing: 8) {
                    Text(L10n.s("Quality"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                    Slider(value: Binding(
                        get: { recipe.quality },
                        set: { q in session.updateSelected { $0.quality = (q * 20).rounded() / 20 } }
                    ), in: DropRecipe.qualityRange)
                    .frame(maxWidth: 180)
                    Text("\(Int((recipe.quality * 100).rounded()))%")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
    }

    private func suffixControls(_ recipe: DropRecipe) -> some View {
        HStack(spacing: 8) {
            TextField(L10n.s("Suffix, e.g. -web"), text: Binding(
                get: { recipe.suffix },
                set: { val in session.updateSelected { $0.suffix = val } }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 220)
            Spacer(minLength: 6)
        }
    }

    private func destinationControls(_ recipe: DropRecipe) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(recipe.destinationURL?.lastPathComponent ?? L10n.s("Not selected"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let path = recipe.destinationURL?.deletingLastPathComponent().path, !path.isEmpty {
                    Text(path)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(recipe.destinationURL?.path ?? L10n.s("Choose a destination folder before running."))
            Spacer(minLength: 8)
            Button(L10n.s("Choose…")) { session.chooseDestination() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func issuesList(_ issues: [DropRecipe.ValidationIssue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
                Text(L10n.s("Recipe configuration is not valid."))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DroppyUI.amber)
                Spacer(minLength: 4)
                TagPill(text: String(issues.count), tint: DroppyUI.amber)
            }
            ForEach(issues, id: \.self) { issue in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 4))
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.top, 5)
                        .accessibilityHidden(true)
                    Text(issue.message)
                        .font(.system(size: 11))
                        .foregroundStyle(DroppyUI.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.s("Recipe configuration is not valid."))
    }

    // MARK: - Drop target, dry-run preview, progress, and summary

    private var runSection: some View {
        SSection(title: L10n.s("Run recipe")) {
            VStack(alignment: .leading, spacing: 12) {
                if let notice = session.actionNotice {
                    DropRecipeNoticeBanner(notice: notice) { session.dismissNotice() }
                }
                if !session.phase.isRunning { DropRecipeTransferCard(session: session) }
                if !session.phase.isRunning { DropRecipeSavedDraftCard(session: session) }
                switch session.phase {
                case .idle:
                    if let recipe = session.selectedRecipe, !session.hasPartPreview {
                        DropRecipeDropZone(
                            recipeName: recipe.name,
                            compact: false,
                            isTargeted: $isDropTargeted,
                            onDrop: { session.stageDrop($0) },
                            onChooseFiles: { session.chooseInputFiles() }
                        )
                    }
                    if let batch = session.stagedBatch {
                        DropRecipePreviewCard(batch: batch, session: session, compact: false)
                            .id(batch.id)
                    }
                case .running(let job):
                    DropRecipeRunningCard(
                        job: job,
                        differsFromSelection: session.activeJobDiffersFromSelection,
                        persistenceError: session.historyStore.runError,
                        onCancel: { session.cancelRun(id: job.id) }
                    )
                case .finished(let summary):
                    DropRecipeSummaryCard(
                        summary: summary,
                        compact: false,
                        persistenceError: session.historyStore.runError,
                        onRetryFailed: session.retryFinishedAction(for: summary),
                        pendingPartCount: session.pendingPartCount,
                        isReviewingPart: session.isReviewingPart,
                        onPreviewNextPart: session.pendingPartCount > 0 ? { session.previewNextPart(after: summary.id) } : nil,
                        remainingIsSaved: session.isPendingPartSaved,
                        onSaveRemaining: session.canSaveRemainingDraft ? { Task { await session.saveRemainingDraft(after: summary.id) } } : nil,
                        isSavingRemaining: session.isChangingDraft,
                        onReceipt: { receiptRequest = DropRecipeReceiptRequest.summary(summary) },
                        onOpenRecent: { _ = DropRecipesWindowController.shared.showRecentBatch(summary.id, activate: false) },
                        onReveal: { _ = session.revealSucceededOutputs(reviewing: summary.id) },
                        onDone: { session.clearBatch(reviewing: summary.id) }
                    )
                }
            }
        }
        .task { await session.ensureDraftLoaded() }
    }
}

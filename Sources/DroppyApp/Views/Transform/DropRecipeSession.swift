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

    struct PendingPart {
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
    @Published var stagedBatch: StagedBatch?
    @Published var phase: Phase = .idle
    @Published var startedJobCount: Int = 0
    @Published var actionNotice: ActionNotice?
    @Published var isReviewingPart = false
    @Published var draftState: DropRecipeHistoryStorage.DraftState?
    @Published var transferInspection: DropRecipeHistoryStorage.TransferInspection?
    @Published var isChangingDraft = false
    @Published var isPreparingBasketReview = false
    @Published var pendingPart: PendingPart?
    @Published var pendingHistoryRemoval: PendingHistoryRemoval?

    var pickDestination: @MainActor (URL?) -> URL?
    var pickInputFiles: @MainActor () -> [URL]
    var revealOutputs: @MainActor ([URL]) -> Void

    var activeTask: Task<Void, Never>?
    var partReviewTask: Task<Void, Never>?
    var draftLoadTask: Task<Void, Never>?
    var basketReviewTask: Task<(inputs: [DropRecipeInput], plan: DropRecipePlan)?, Never>?
    var basketReviewWasCancelled = false
    var stagingGeneration = UUID()
    var isPicking = false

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
        draftLoadTask?.cancel()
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
    var canReplaceStaging: Bool {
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

}

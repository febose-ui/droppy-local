import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
                                .font(DroppyUI.emphasisFont(.semibold))
                            if historyStore.isLoaded, !historyStore.batches.isEmpty {
                                TagPill(text: String(historyStore.batches.count), tint: accentColor)
                            }
                        }
                        Text(L10n.s("Search retained original and output names without checking files."))
                            .font(DroppyUI.bodyFont())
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
                                .font(DroppyUI.emphasisFont(.semibold))
                            Text(L10n.s("Names are search clues only. Reveal and recovery actions check the real files again."))
                                .font(DroppyUI.bodyFont())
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
                                .font(DroppyUI.bodyFont(.medium))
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
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if session.draftState == .unreadable {
                        Text(L10n.s("The saved remainder could not be read. Retry and remaining-file previews are unavailable."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !historyStore.isLoaded {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Loading recent batches…"))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                        }
                    } else if historyStore.isEditing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Updating recent batches… Results follow the latest finished write."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    if !selectedOutputs.isEmpty || basketFeedback != nil {
                        basketSelectionPanel
                    }

                    if let jobScopeNotice {
                        Text(jobScopeNotice)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if historyStore.isLoaded && !searchIndexReady {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.s("Preparing the in-memory search index…"))
                                .font(DroppyUI.bodyFont())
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
                                .font(DroppyUI.bodyFont())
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
                                .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.s("Search stays in memory. Files are checked only when you choose Reveal, retry, remaining files, or Check files now."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if legacyNote {
                    Text(L10n.s("Some older records are incomplete. Files they omitted cannot be found or recovered here."))
                        .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont(.semibold))
                TagPill(text: scope.isComplete ? L10n.s("Complete") : L10n.s("Incomplete"),
                        tint: scope.isComplete ? accentColor : warningColor)
                Spacer(minLength: 4)
                Button(L10n.s("Show all batches")) { exitJobScope() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Text(jobScopeSummary(scope))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 31)
            ForEach(scope.members, id: \.id) { member in
                HStack(spacing: 6) {
                    if let label = scope.partLabel(for: member) {
                        if let total = label.total {
                            Text(L10n.f("Part %lld of %lld", label.index, total))
                                .font(DroppyUI.bodyFont(.semibold))
                        } else {
                            Text(L10n.f("Part %lld", label.index))
                                .font(DroppyUI.bodyFont(.semibold))
                        }
                    }
                    if member.isInterrupted {
                        TagPill(text: L10n.s("Interrupted"), tint: warningColor)
                    }
                    Spacer(minLength: 4)
                    Text(groupContext(member))
                        .font(DroppyUI.bodyFont())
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
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(Color.secondary)
                        TagPill(text: L10n.s("Missing"), tint: warningColor)
                        Spacer(minLength: 4)
                    }
                }
            }
            if !scope.coverageProven {
                Text(L10n.s("This job's approved parts aren't all accounted for in history."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.s("Only batches proven to belong to this job are shown. Older records without job links remain separate."))
                .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(handoff.records.enumerated()), id: \.offset) { _, record in
                    jobRemainderRecord(record)
                }
                if !handoff.records.contains(where: { jobRemainderCanOpen($0) }) {
                    Text(L10n.s("Finish or clear the open preview or running job before reviewing the saved remainder."))
                        .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let path = recipe.destinationPath {
                    Label(path, systemImage: "folder")
                        .font(DroppyUI.bodyFont())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            if overlapsDraft {
                Text(L10n.s("The same files are also still in the saved draft."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if alreadyStaged {
                Text(L10n.s("This remainder is already staged for review."))
                    .font(DroppyUI.bodyFont())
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
                        .font(DroppyUI.bodyFont())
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
                            .font(DroppyUI.emphasisFont(.semibold))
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
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                    Text(groupContext(group.batch))
                        .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont())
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
                            .font(DroppyUI.emphasisFont(.semibold))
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
                        .font(DroppyUI.captionFont())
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
                        .font(DroppyUI.captionFont())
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
                    .font(DroppyUI.captionFont())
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
                        .font(DroppyUI.bodyFont(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Only completed rows can be selected. Files are checked again at the moment they enter Basket."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            if !selectedOutputs.isEmpty {
                Text(L10n.f("Selected outputs: %@", selectionSummaryNames))
                    .font(DroppyUI.bodyFont())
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
                    .font(DroppyUI.bodyFont(.medium))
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
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if basketFeedback.slot >= 0 {
                        Text(L10n.f("Destination: %@", BasketSlots.label(forSlot: basketFeedback.slot)))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(Color.secondary)
                    }
                    Text(basketFeedbackSummary(basketFeedback))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(basketFeedback.missingCount == 0 && basketFeedback.changedCount == 0
                                         && !basketFeedback.destinationRequiresReselection
                                         ? accentColor : warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(basketFeedbackSummary(basketFeedback))
                    if basketFeedback.changedCount > 0 {
                        Text(L10n.s("Changed files were not copied. Review them again to park their current contents."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(basketFeedback.duplicateLocations) { location in
                        Text(L10n.f("%@ already in %@", duplicateName(for: location.reportID), BasketSlots.label(forSlot: location.slot)))
                            .font(DroppyUI.captionFont())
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

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Focused, snapshot-only Find in Recent surface shared by the narrow runner
/// and Settings. Opening it explicitly may load the existing history cache once;
/// editing the query or outcome only filters the in-memory snapshot.
struct DropRecipeRecentSearchView: View {
    @ObservedObject var session: DropRecipeSession
    @ObservedObject var historyStore: DropRecipeHistoryStore
    @ObservedObject var l10n = L10n.shared
    let compact: Bool
    let onStaged: () -> Void
    /// Parent surfaces (the Recent batch cards) ask this view to open scoped
    /// to one proven job by writing a batch id here; the view consumes it.
    let jobScopeRequest: Binding<UUID?>
    /// Exact expanded-batch request to review that batch's durable successful
    /// outputs in the explicit Basket selection panel. Consumed once.
    let basketReviewRequest: Binding<UUID?>

    @State var isOpen = false
    @State var query = ""
    @State var filter = DropRecipeRecentSearchFilter.all
    @State var searchSnapshot: DropRecipeRecentSearchSnapshot?
    @State var indexedBatches: [DropRecipeBatchRecord] = []
    @State var indexGeneration = 0
    // Ordered intentionally: this array is the publication order. Membership
    // is by durable batch/report identity, so narrowing or broadening the query
    // never loses selections made in another visible group.
    @State var selectedOutputs: [DropRecipeRecentOutputSelection]
    @State var basketAdditionInProgress = false
    @State var signetCaptureTask: Task<Void, Never>?
    @State var basketFeedback: BasketVerifiedOutputAdditionReport?
    @State var selectedDestinationSlot = -1
    @State var explicitDestinationTopology: BasketSlotTopology?
    @State var destinationContext: BasketVerifiedOutputDestinationContext?
    @State var receiptRequest: DropRecipeReceiptRequest?
    /// Deliberate "View job results" scope: the proven job members pinned at
    /// open time. Nil means the ordinary whole-archive search.
    @State var jobScope: DropRecipeJobResultsScope?
    /// One-shot message shown after the scope was invalidated by an archive
    /// change; cleared on the next scope change or close.
    @State var jobScopeNotice: String?
    @FocusState var searchFocused: Bool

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
    var scopedBatches: [DropRecipeBatchRecord] {
        jobScope?.members ?? historyStore.batches
    }

    var results: DropRecipeRecentSearchResults {
        if let searchSnapshot, indexedBatches == scopedBatches {
            if jobScope != nil && !hasQuery {
                return searchSnapshot.browse(filter: filter)
            }
            return searchSnapshot.search(query: query, filter: filter)
        }
        return DropRecipeRecentSearchResults(
            scannedRowCount: 0, groups: [], totalMatchCount: 0, shownMatchCount: 0,
            hasLegacyOmissionsInMatches: false,
            hasLegacyOmissionsInSnapshot: scopedBatches.contains(where: DropRecipeRecentSearch.hasLegacyOmissions)
        )
    }

    var searchIndexReady: Bool {
        searchSnapshot != nil && indexedBatches == scopedBatches
    }

    var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var recoveryActionsReady: Bool {
        session.draftState != nil && session.transferInspection != nil
            && !session.hasUnresolvedTransfer && session.draftState != .unreadable
    }

    var accentColor: Color { Color(nsColor: .systemGreen) }
    var warningColor: Color { Color(nsColor: .systemOrange) }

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
                            .frame(height: 24)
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
}

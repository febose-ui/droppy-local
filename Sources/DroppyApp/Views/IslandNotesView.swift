import SwiftUI
import UniformTypeIdentifiers

/// Notes & to-dos: an add field, then "To do" (starred first) and "Done" as soft
/// cards. Tap a note's text to edit it. The star marks it important; the menu can
/// show a starred note on the closed notch, edit it or delete it. Star and menu
/// show on hover unless the note is starred, so resting rows stay quiet.
struct IslandNotesView: View {
    @ObservedObject var store: DroppyStore
    let island: IslandState
    /// Only for notes handed to an agent: their live status.
    @ObservedObject var agents = AgentMonitor.shared
    /// The note whose "Hand to an agent" chooser is open.
    @State var handoffNoteID: UUID?

    @State var draft = ""
    @State var important = false
    /// The note open in place, its title as typed, and whether clearing it asked to delete.
    @State var expandedID: UUID?
    @State var editTitle = ""
    @State var confirmDeleteID: UUID?
    /// The row the arrow keys are on, and the note being dragged to a new place.
    @State var selectedID: UUID?
    @State var draggingID: UUID?
    @State var isDropTargeted = false
    @State var query = ""
    @State var tagFilter: String?
    @State var searchShown = false
    /// The Done list shows its latest few until asked for the rest.
    @State var doneExpanded = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    static let searchThreshold = 8
    var showsSearch: Bool { store.notes.count >= Self.searchThreshold || searchShown || tagFilter != nil || !query.isEmpty }
    static let noteDragType = UTType(exportedAs: "local.febose.droppy.note")
    enum EditingField: Hashable {
        case draft, title(UUID), body(UUID), item(UUID), list, search
        var isText: Bool { self != .list }
        /// The note a field belongs to, if any.
        func belongs(to id: UUID) -> Bool {
            switch self {
            case .title(let n), .body(let n): n == id
            case .item: true // checklist items only exist inside the open note
            default: false
            }
        }
    }
    /// An open note keeps the island open even when focus moves to the list
    /// (a button in the card can do that). `??` binds looser than `||`, so the
    /// parenthesised form is required; keep the logic here for tests.
    static func keepsIslandOpen(field: EditingField?, noteExpanded: Bool) -> Bool {
        (field?.isText ?? false) || noteExpanded
    }
    @FocusState var editing: EditingField?
    /// The removal the "Deleted · Undo" bar offers; it goes after `undoBarSeconds`.
    @State var undoBarID: UUID?
    static let undoBarSeconds: TimeInterval = 5
    /// Snapshots only: open with the bar for the latest removal showing.
    @MainActor static var previewShowsUndo = false
    /// Snapshots only: text already in the add field.
    @MainActor static var previewDraft: String?
    /// Snapshots only: open this note in place.
    @MainActor static var previewExpanded: UUID?
    /// Snapshots only: show the hand-off chooser for this note.
    @MainActor static var previewHandoff: UUID?
    /// Snapshots only: start filtered by this tag.
    @MainActor static var previewTag: String?

    init(store: DroppyStore, island: IslandState) {
        self.store = store
        self.island = island
        _undoBarID = State(initialValue: Self.previewShowsUndo ? store.noteRemovals.last?.id : nil)
        _draft = State(initialValue: Self.previewDraft ?? "")
        _expandedID = State(initialValue: Self.previewExpanded)
        _handoffNoteID = State(initialValue: Self.previewHandoff)
        _tagFilter = State(initialValue: Self.previewTag)
        _editTitle = State(initialValue: store.notes.first { $0.id == Self.previewExpanded }?.text ?? "")
    }

    var pendingCount: Int { store.notes.filter { !$0.isCompleted }.count }
    var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var shownNoteID: UUID? { store.pinnedNote?.id }

    /// Overdue and dated soonest first, then starred, then hand order; finished newest first.
    /// Narrowed by the search and the tag filter.
    var ordered: (pending: [IslandNote], done: [IslandNote]) {
        let shown = store.notes.filter { note in
            (tagFilter.map { note.tags.contains($0) } ?? true) && NoteText.matches(note, query: query)
        }
        return NoteDue.ordered(shown)
    }

    /// The date the add field has found, unless Backspace or a click turned it down.
    @State var dismissedPhrase: String?
    /// The phrase to turn down when `new` is `old` less its last character and
    /// `old` showed a date chip; nil for any other edit.
    static func dateTurnedDown(old: String, new: String, dismissed: String?, now: Date = Date()) -> String? {
        guard new.count == old.count - 1, old.hasPrefix(new),
              let match = NoteDateParser.parse(old.trimmingCharacters(in: .whitespacesAndNewlines), now: now),
              match.phrase != dismissed, !match.title.isEmpty else { return nil }
        return match.phrase
    }

    var draftMatch: NoteDateParser.Match? {
        guard !trimmedDraft.isEmpty, let match = NoteDateParser.parse(trimmedDraft),
              match.phrase != dismissedPhrase, !match.title.isEmpty else { return nil }
        return match
    }

    var body: some View {
        IslandPageTemplate(
            icon: "note.text",
            iconTint: DroppyUI.caution,
            title: L10n.s("Notes"),
            subtitle: "",
            card: { notesCard }
        )
        .tag(NoteDue.headerTag(store.notes),
             tint: pendingCount == 0 ? DroppyUI.success : DroppyUI.amber)
        .onChange(of: editing) { _, new in
            island.isEditingText = Self.keepsIslandOpen(field: new, noteExpanded: expandedID != nil)
            island.lastInteraction = Date()
            // Focus moving to the add field, search or another note closes the open one.
            // The list itself can take focus from a click on a button inside the card, so it doesn't.
            if let open = expandedID, let new, new != .list, !new.belongs(to: open) { collapse(open) }
        }
        .onChange(of: editTitle) { _, title in
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let open = expandedID, !trimmed.isEmpty else { return }
            if confirmDeleteID == open { confirmDeleteID = nil }
            store.updateNote(id: open) { $0.text = trimmed }
        }
        .onDisappear {
            if let open = expandedID, !collapse(open) {
                // Closing the island mid-question keeps the note as it was.
                expandedID = nil
                confirmDeleteID = nil
            }
            island.isEditingText = false
            draggingID = nil
        }
        .onReceive(island.$composeNote) { wanted in
            guard wanted else { return }
            island.makeKey()
            // @Published sends before it stores, so the reset waits a turn or it's overwritten.
            DispatchQueue.main.async {
                island.composeNote = false
                focusComposer()
            }
        }
        .onChange(of: store.noteRemovals.last?.id) { _, latest in
            withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { undoBarID = latest }
            guard let latest else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoBarSeconds) {
                guard undoBarID == latest else { return }
                withAnimation(ListMotion.animation(.easeOut(duration: 0.2), reduceMotion: reduceMotion)) { undoBarID = nil }
            }
        }
        .background {
            ZStack {
                // ⌘Z outside a text field; inside one, the field's own undo wins.
                Button(L10n.s("Undo"), action: undo)
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(store.noteRemovals.isEmpty || editing?.isText == true)
                Button(L10n.s("New note")) { focusComposer() }
                    .keyboardShortcut("n", modifiers: .command)
                Button(L10n.s("Search notes")) {
                    searchShown = true
                    if let open = expandedID, !collapse(open) { return }
                    DispatchQueue.main.async { editing = .search }
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    var dropHint: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square").font(DroppyUI.font(22, .light))
            Text(L10n.s("Drop to make a note")).font(DroppyUI.emphasisFont(.semibold))
            Text(L10n.s("Text, a link or files: they're kept with the note")).font(DroppyUI.bodyFont()).opacity(0.6)
        }
        .foregroundStyle(DroppyUI.amber)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(DroppyUI.amber.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
        .allowsHitTesting(false)
    }

    var undoBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(0.55))
                .accessibilityHidden(true)
            Text(store.noteRemovals.last?.label ?? L10n.s("Deleted"))
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(0.85))
            Text("\u{00B7}").foregroundStyle(DroppyUI.whiteForeground(0.3))
            Button(action: undo) {
                HStack(spacing: 5) {
                    Text(L10n.s("Undo")).font(DroppyUI.emphasisFont(.semibold))
                    Text("\u{2318}Z").font(DroppyUI.bodyFont(.medium).monospaced()).opacity(0.6)
                }
                .foregroundStyle(DroppyUI.amber)
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Bring it back (\u{2318}Z)"))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, DroppyUI.Space.l)
        .frame(height: 30)
        .background(DroppyUI.Palette.noteChrome, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 1))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
        .padding(.bottom, DroppyUI.Space.xs)
    }

    func undo() {
        mutate { _ = store.undoNoteRemoval() }
        island.lastInteraction = Date()
    }

    // MARK: Card

    var notesCard: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            composer
            if showsSearch { searchRow }
            if store.notes.isEmpty {
                emptyState
            } else {
                // Type-erased on purpose: the scroll/gesture/mask chain is the
                // deepest opaque-type nesting in the app, and copying it whole
                // in a fresh hosting view overflowed debug stacks. AnyView caps
                // the depth here; the type cost of the erasure is negligible
                // against a layout pass.
                AnyView(ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        let ordered = ordered
                        LazyVStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                            if ordered.pending.isEmpty, ordered.done.isEmpty {
                                Text(tagFilter.map { tag in
                                    query.isEmpty ? L10n.f("No notes tagged #%@", tag) : L10n.f("No notes tagged #%@ match", tag)
                                } ?? L10n.f("No notes match \u{201C}%@\u{201D}", query))
                                    .font(DroppyUI.emphasisFont())
                                    .foregroundStyle(DroppyUI.whiteForeground(0.45))
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, DroppyUI.Space.xxl)
                            }
                            pendingSections(ordered.pending)
                            doneSection(ordered.done)
                        }
                        .padding(.bottom, DroppyUI.Space.s)
                        // A note added from Clips or a reminder, or one that
                        // lands in another group as its due date passes, eases
                        // in and out; typing and opening a note don't change ids.
                        .listMotion(value: ordered.pending.map(\.id) + shownDone(ordered.done).map(\.id))
                        .background {
                            // A click on the empty part of the page closes the open note.
                            // The hit area exists only while there is something to close;
                            // otherwise it needlessly nests another gesture into every
                            // empty/search render (and deepens SwiftUI's gesture type).
                            if expandedID != nil {
                                Color.clear.contentShape(Rectangle()).onTapGesture {
                                    if let open = expandedID { collapse(open) }
                                }
                            }
                        }
                    }
                    .bottomScrollFade()
                    .onChange(of: expandedID) { _, id in
                        guard let id else { return }
                        withAnimation(ListMotion.animation(.easeOut(duration: 0.2), reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .top) }
                    }
                    .onChange(of: selectedID) { _, id in
                        guard let id else { return }
                        withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) { proxy.scrollTo(id) }
                    }
                    .focusable()
                    .focused($editing, equals: .list)
                    .focusEffectDisabled()
                    .onKeyPress(phases: .down) { press in handleListKey(press) }
                }
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 22)
                    }
                })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if undoBarID != nil, !store.noteRemovals.isEmpty {
                undoBar.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onDrop(of: NoteCapture.dropTypes, isTargeted: $isDropTargeted) { providers in
            NoteCapture.load(providers) { draft in
                guard let draft else { return }
                mutate { _ = store.addNote(draft) }
            }
            island.lastInteraction = Date()
            return true
        }
        .overlay {
            if isDropTargeted { dropHint }
        }
        .overlay {
            if let id = handoffNoteID, let note = store.notes.first(where: { $0.id == id }) {
                HandoffChooser(note: note, recentFolders: recentFolders, onCancel: {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { handoffNoteID = nil }
                    island.isEditingText = false
                }, onStart: { tool, folder in
                    startHandoff(note, tool: tool, folder: folder)
                }, island: island)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .onChange(of: agents.sessions.map(\.id) + agents.sessions.map { $0.isWorking ? "w" : "i" }) { _, _ in
            recordFinishedHandoffs(agents.sessions)
        }
    }




}

/// One note as a soft card: a round check, the title (tap to open it), a line
/// of facts (due, checklist progress, body preview), and a star and menu that
/// show on hover or when the row is selected, the star staying when it's set.

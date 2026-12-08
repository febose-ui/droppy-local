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
    @ObservedObject private var agents = AgentMonitor.shared
    /// The note whose "Hand to an agent" chooser is open.
    @State private var handoffNoteID: UUID?

    @State private var draft = ""
    @State private var important = false
    /// The note open in place, its title as typed, and whether clearing it asked to delete.
    @State private var expandedID: UUID?
    @State private var editTitle = ""
    @State private var confirmDeleteID: UUID?
    /// The row the arrow keys are on, and the note being dragged to a new place.
    @State private var selectedID: UUID?
    @State private var draggingID: UUID?
    @State private var isDropTargeted = false
    @State private var query = ""
    @State private var tagFilter: String?
    @State private var searchShown = false
    /// The Done list shows its latest few until asked for the rest.
    @State private var doneExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let searchThreshold = 8
    private var showsSearch: Bool { store.notes.count >= Self.searchThreshold || searchShown || tagFilter != nil || !query.isEmpty }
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
    @FocusState private var editing: EditingField?
    /// The removal the "Deleted · Undo" bar offers; it goes after `undoBarSeconds`.
    @State private var undoBarID: UUID?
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

    private var pendingCount: Int { store.notes.filter { !$0.isCompleted }.count }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownNoteID: UUID? { store.pinnedNote?.id }

    /// Overdue and dated soonest first, then starred, then hand order; finished newest first.
    /// Narrowed by the search and the tag filter.
    private var ordered: (pending: [IslandNote], done: [IslandNote]) {
        let shown = store.notes.filter { note in
            (tagFilter.map { note.tags.contains($0) } ?? true) && NoteText.matches(note, query: query)
        }
        return NoteDue.ordered(shown)
    }

    /// The date the add field has found, unless Backspace or a click turned it down.
    @State private var dismissedPhrase: String?
    /// The phrase to turn down when `new` is `old` less its last character and
    /// `old` showed a date chip; nil for any other edit.
    static func dateTurnedDown(old: String, new: String, dismissed: String?, now: Date = Date()) -> String? {
        guard new.count == old.count - 1, old.hasPrefix(new),
              let match = NoteDateParser.parse(old.trimmingCharacters(in: .whitespacesAndNewlines), now: now),
              match.phrase != dismissed, !match.title.isEmpty else { return nil }
        return match.phrase
    }

    private var draftMatch: NoteDateParser.Match? {
        guard !trimmedDraft.isEmpty, let match = NoteDateParser.parse(trimmedDraft),
              match.phrase != dismissedPhrase, !match.title.isEmpty else { return nil }
        return match
    }

    var body: some View {
        IslandPageTemplate(
            icon: "note.text",
            iconTint: Color(hex: 0xFBBF24),
            title: L10n.s("Notes"),
            subtitle: "",
            card: { notesCard }
        )
        .tag(NoteDue.headerTag(store.notes),
             tint: pendingCount == 0 ? Color(hex: "#5FD49A") : DroppyUI.amber)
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

    private var dropHint: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square").font(DroppyUI.font(22, .light))
            Text(L10n.s("Drop to make a note")).font(DroppyUI.font(13, .semibold))
            Text(L10n.s("Text, a link or files: they're kept with the note")).font(DroppyUI.font(11)).opacity(0.6)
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

    private var undoBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .accessibilityHidden(true)
            Text(store.noteRemovals.last?.label ?? L10n.s("Deleted"))
                .font(DroppyUI.font(12, .medium))
                .foregroundStyle(.white.opacity(0.85))
            Text("\u{00B7}").foregroundStyle(.white.opacity(0.3))
            Button(action: undo) {
                HStack(spacing: 5) {
                    Text(L10n.s("Undo")).font(DroppyUI.font(12, .semibold))
                    Text("\u{2318}Z").font(.system(size: 10.5, weight: .medium).monospaced()).opacity(0.6)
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
        .background(Color(hex: 0x1C1C1F), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 1))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
        .padding(.bottom, DroppyUI.Space.xs)
    }

    private func undo() {
        mutate { _ = store.undoNoteRemoval() }
        island.lastInteraction = Date()
    }

    // MARK: Card

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            composer
            if showsSearch { searchRow }
            if store.notes.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        let ordered = ordered
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if ordered.pending.isEmpty, ordered.done.isEmpty {
                                Text(tagFilter.map { tag in
                                    query.isEmpty ? L10n.f("No notes tagged #%@", tag) : L10n.f("No notes tagged #%@ match", tag)
                                } ?? L10n.f("No notes match \u{201C}%@\u{201D}", query))
                                    .font(DroppyUI.font(12))
                                    .foregroundStyle(.white.opacity(0.45))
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
                            Color.clear.contentShape(Rectangle()).onTapGesture { if let open = expandedID { collapse(open) } }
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
                }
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

    /// "To do", or, once the notes are due at different times, Overdue / Today /
    /// Upcoming / Anytime. A short list of undated notes keeps its plain "To do".
    @ViewBuilder
    private func pendingSections(_ pending: [IslandNote]) -> some View {
        let groups = NoteDue.groups(pending)
        if groups.count > 1 {
            ForEach(groups, id: \.group) { entry in
                section(Self.title(for: entry.group), entry.notes, tint: Self.tint(for: entry.group))
            }
        } else {
            section(L10n.s("To do"), pending)
        }
    }

    static func title(for group: NoteDue.Group) -> String {
        switch group {
        case .overdue: L10n.s("Overdue")
        case .today: L10n.s("Today")
        case .upcoming: L10n.s("Upcoming")
        case .anytime: L10n.s("Anytime")
        }
    }

    static func tint(for group: NoteDue.Group) -> Color {
        switch group {
        case .overdue: Color(hex: "#FF6B6B")
        case .today: DroppyUI.amber
        case .upcoming, .anytime: .white.opacity(0.45)
        }
    }

    /// Everything while searching, filtering or short; otherwise the latest few.
    private var showsAllDone: Bool { doneExpanded || !query.isEmpty || tagFilter != nil }

    private func shownDone(_ done: [IslandNote]) -> [IslandNote] {
        showsAllDone || done.count <= NoteDue.doneShownByDefault ? done : Array(done.prefix(NoteDue.doneShownByDefault))
    }

    @ViewBuilder
    private func doneSection(_ done: [IslandNote]) -> some View {
        let hidden = done.count - shownDone(done).count
        let collapsible = query.isEmpty && tagFilter == nil && done.count > NoteDue.doneShownByDefault
        section(L10n.s("Done"), shownDone(done), total: done.count, trailing: {
            HStack(spacing: 10) {
                if collapsible {
                    Button {
                        withAnimation(ListMotion.animation(reduceMotion: reduceMotion)) { doneExpanded.toggle() }
                    } label: {
                        Text(hidden > 0 ? L10n.f("Show %lld more", hidden) : L10n.s("Show less"))
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityValue(doneExpanded ? L10n.s("Expanded") : L10n.s("Collapsed"))
                }
                clearDoneButton
            }
        })
    }

    @ViewBuilder
    private func section<Trailing: View>(_ title: String, _ notes: [IslandNote],
                                         tint: Color = .white.opacity(0.45), total: Int? = nil,
                                         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(DroppyUI.font(11, .semibold))
                        .foregroundStyle(tint)
                    Text("\(total ?? notes.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.horizontal, DroppyUI.Space.xs)
                        .frame(height: 15)
                        .background(.white.opacity(0.07), in: Capsule())
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.horizontal, DroppyUI.Space.xxs)
                ForEach(notes) { note in
                    Group {
                        if expandedID == note.id {
                            NoteEditorCard(note: note, title: $editTitle, focus: $editing,
                                           confirmingDelete: confirmDeleteID == note.id,
                                           update: { change in store.updateNote(id: note.id, change) },
                                           close: {
                                               guard collapse(note.id) else { return }
                                               selectedID = note.id
                                               editing = .list
                                           },
                                           toggleDone: { perform(.toggleDone, on: note) },
                                           toggleStar: { perform(.toggleStar, on: note) },
                                           confirmDelete: {
                                               confirmDeleteID = nil
                                               expandedID = nil
                                               perform(.delete, on: note)
                                           },
                                           keepNote: {
                                               confirmDeleteID = nil
                                               editTitle = note.text
                                               collapse(note.id)
                                           })
                        } else {
                            NoteRow(note: note, isShown: note.id == shownNoteID,
                                    canShowInIsland: store.showPinnedNote && note.isImportant && !note.isCompleted,
                                    isSelected: selectedID == note.id && editing == .list,
                                    handoff: handoffStatus(note),
                                    activeTag: tagFilter,
                                    act: { perform($0, on: note) })
                                .opacity(draggingID == note.id ? 0.5 : 1)
                                .onDrag {
                                    draggingID = note.id
                                    let provider = NSItemProvider()
                                    provider.registerDataRepresentation(forTypeIdentifier: Self.noteDragType.identifier, visibility: .ownProcess) { done in
                                        done(Data(note.id.uuidString.utf8), nil)
                                        return nil
                                    }
                                    return provider
                                }
                                .onDrop(of: [Self.noteDragType], delegate: NoteReorderDrop(target: note.id, store: store, dragging: $draggingID))
                        }
                    }
                    .id(note.id)
                    .transition(ListMotion.row)
                }
            }
            .transition(ListMotion.fade)
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(DroppyUI.font(15))
                .foregroundStyle(editing == .draft ? Color(hex: 0xFBBF24) : .white.opacity(0.3))

            TextField("", text: $draft, prompt: Text(L10n.s("Add a note or to-do\u{2026}")).foregroundStyle(.white.opacity(0.35)))
                .textFieldStyle(.plain)
                .font(DroppyUI.font(13))
                .foregroundStyle(.white)
                .focused($editing, equals: .draft)
                .onSubmit(addNote)
                .onExitCommand { enterList() }
                .onKeyPress(.downArrow) {
                    enterList()
                    return .handled
                }
                .onChange(of: draft) { old, text in
                    if text.isEmpty { dismissedPhrase = nil }
                    // The first Backspace at the end after a date was found turns the date
                    // down and keeps the words. (The field's editor takes the key before
                    // SwiftUI's key handlers, so it's read from the text.)
                    if let match = Self.dateTurnedDown(old: old, new: text, dismissed: dismissedPhrase) {
                        draft = old
                        withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { dismissedPhrase = match }
                    }
                }

            if let match = draftMatch {
                Button {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { dismissedPhrase = match.phrase }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar").font(DroppyUI.font(9.5, .semibold))
                        Text(NoteDue.label(due: match.dueAt, hasTime: match.hasTime)).font(DroppyUI.font(11, .semibold))
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .frame(height: 20)
                    .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                    .fixedSize()
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.suggestedDue(label: NoteDue.label(due: match.dueAt, hasTime: match.hasTime)))
                .accessibilityHint(L10n.s("Keeps the phrase as text instead of a due date"))
                .help(L10n.f("Due %@ from \u{201C}%@\u{201D}. Backspace or click to keep it as text.", NoteDue.label(due: match.dueAt, hasTime: match.hasTime), match.phrase))
                .transition(.scale.combined(with: .opacity))
            }

            Button { important.toggle() } label: {
                Image(systemName: important ? "star.fill" : "star")
                    .font(DroppyUI.font(12))
                    .foregroundStyle(important ? DroppyUI.amber : .white.opacity(0.3))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.starToggle(isStarred: important, subject: ""))
            .accessibilityAddTraits(important ? .isSelected : [])
            .help(important ? L10n.s("Starred: shows in the island") : L10n.s("Star to show it in the island"))

            if !trimmedDraft.isEmpty {
                Button(action: addNote) {
                    Image(systemName: "arrow.up")
                        .font(DroppyUI.font(10, .bold))
                        .foregroundStyle(AgentInk.onBright)
                        .frame(width: 22, height: 22)
                        .background(Color(hex: 0xFBBF24), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Add note"))
                .help(L10n.s("Add (Return)"))
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 38)
        .background(.white.opacity(editing == .draft ? 0.07 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(editing == .draft ? Color(hex: 0xFBBF24).opacity(0.45) : .white.opacity(0.06), lineWidth: 1)
        }
        .animation(ListMotion.animation(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: editing == .draft)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: trimmedDraft.isEmpty)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: draftMatch?.phrase)
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white.opacity(editing == .search ? 0.7 : 0.35))
            TextField("", text: $query, prompt: Text(L10n.s("Search notes")).foregroundStyle(.white.opacity(0.3)))
                .textFieldStyle(.plain)
                .font(DroppyUI.font(12))
                .foregroundStyle(.white)
                .focused($editing, equals: .search)
                .onExitCommand {
                    if query.isEmpty { searchShown = false; enterList() } else { query = "" }
                }
                .onSubmit { enterList() }
            if let tagFilter {
                Button { withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { self.tagFilter = nil } } label: {
                    HStack(spacing: 4) {
                        Text("#" + tagFilter).font(DroppyUI.font(11, .semibold))
                        Image(systemName: "xmark").font(DroppyUI.font(8, .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(TagChip.tint)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .frame(height: 20)
                    .background(TagChip.tint.opacity(0.15), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Remove #%@ filter", tagFilter))
                .help(L10n.s("Show every note"))
            }
            if !query.isEmpty {
                Text("\(ordered.pending.count + ordered.done.count)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(DroppyUI.font(11)).foregroundStyle(.white.opacity(0.35))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Clear search"))
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 30)
        .background(.white.opacity(editing == .search ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.pencil")
                .font(DroppyUI.font(22, .light))
                .foregroundStyle(Color(hex: 0xFBBF24).opacity(0.8))
                .accessibilityHidden(true)
            Text(L10n.s("Nothing here yet"))
                .font(DroppyUI.font(13, .semibold))
                .foregroundStyle(.white.opacity(0.9))
            VStack(spacing: 5) {
                Text(L10n.s("Type above and press Return. Add a time in plain words, like \u{201C}call mum tomorrow 5pm\u{201D}, \u{201C}fri\u{201D} or \u{201C}in 2h\u{201D}, and it becomes the due date."))
                Text(L10n.s("Drop text, a link or a file here to keep it in a note. Star one to keep it on the closed notch."))
            }
            .font(DroppyUI.font(11.5))
            .foregroundStyle(.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320)
            Button {
                island.makeKey()
                editing = .draft
            } label: {
                Text(L10n.s("Write a note"))
                    .font(DroppyUI.font(11, .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, DroppyUI.Space.ml)
                    .frame(height: 28)
                    .background(.white.opacity(0.92), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .padding(.top, DroppyUI.Space.xxs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clearDoneButton: some View {
        Button {
            mutate { store.clearCompletedNotes() }
        } label: {
            Text(L10n.s("Clear"))
                .font(DroppyUI.font(11, .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Clear completed notes"))
        .help(L10n.s("Remove finished notes"))
    }

    // MARK: Actions

    /// Note changes animate their rows in and out; typing stays instant.
    private func mutate(_ change: () -> Void) {
        withAnimation(ListMotion.animation(reduceMotion: reduceMotion), change)
    }

    private func addNote() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }
        let match = draftMatch
        mutate {
            store.addNote(text: match?.title ?? text, isImportant: important, dueAt: match?.dueAt, dueHasTime: match?.hasTime ?? true)
        }
        draft = ""
        important = false
        dismissedPhrase = nil
    }

    private func perform(_ action: NoteRow.Action, on note: IslandNote) {
        island.lastInteraction = Date()
        draggingID = nil // a drag that was let go outside a row never told us
        switch action {
        case .toggleDone: mutate { store.toggleNoteCompleted(note.id) }
        case .toggleStar: mutate { store.toggleNoteImportant(note.id) }
        case .showInIsland: store.pinnedNoteID = note.id
        case .beginEdit: expand(note)
        case .delete:
            if expandedID == note.id { expandedID = nil; confirmDeleteID = nil }
            mutate { store.deleteNote(id: note.id) }
        case .setDue(let date, let hasTime):
            mutate { store.updateNote(id: note.id) { $0.dueAt = date; $0.dueHasTime = hasTime; $0.remindAt = nil; $0.remindedFor = nil } }
        case .snooze(let option): NoteReminders.shared.snooze(note.id, option)
        case .handOff:
            island.isEditingText = true
            withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { handoffNoteID = note.id }
        case .filterTag(let tag):
            withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { tagFilter = tagFilter == tag ? nil : tag }
        case .openHandoff:
            guard let handoff = note.handoff, let session = NoteHandoffs.session(for: handoff, in: agents.sessions) else { return }
            AgentLauncher.open(session, fallback: {})
        }
    }

    // MARK: Agents

    /// The live state of the session a note was handed to.
    private func handoffStatus(_ note: IslandNote) -> NoteHandoffs.Status? {
        guard let handoff = note.handoff, !note.isCompleted else { return nil }
        return NoteHandoffs.status(handoff, session: NoteHandoffs.session(for: handoff, in: agents.sessions), now: Date())
    }

    /// Folders of earlier hand-offs, then where agents have worked lately, newest first.
    private var recentFolders: [String] {
        let fromAgents = agents.sessions.sorted { $0.statusSince > $1.statusSince }.compactMap(\.repoPath)
        let fromNotes = store.notes.compactMap(\.handoff).sorted { $0.launchedAt > $1.launchedAt }.map(\.folder)
        var seen = Set<String>()
        return (fromNotes + fromAgents).filter { path in
            var isFolder: ObjCBool = false
            return seen.insert(path).inserted && FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
        }.prefix(6).map { $0 }
    }

    private func startHandoff(_ note: IslandNote, tool: AgentSession.Tool, folder: URL) {
        switch NoteHandoffs.start(note, tool: tool, folder: folder) {
        case .success(let handoff):
            store.updateNote(id: note.id) { $0.handoff = handoff }
            LiveActivityCenter.shared.announce(L10n.f("Handed to %@", tool.rawValue), symbol: "paperplane.fill", tint: "#FBBF24")
        case .failure(let error):
            let message = switch error {
            case .notInstalled: L10n.f("%@ isn't installed", tool.rawValue)
            case .folderMissing: L10n.s("That folder is gone")
            case .couldNotWrite, .terminalFailed: L10n.s("Couldn't open Terminal")
            }
            LiveActivityCenter.shared.announce(message, symbol: "exclamationmark.triangle.fill", tint: "#FF6B6B")
        }
        withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { handoffNoteID = nil }
        island.isEditingText = false
    }

    /// Remembers when a handed-off agent finished, so the note still says so once its session is gone.
    private func recordFinishedHandoffs(_ sessions: [AgentSession]) {
        let now = Date()
        for note in store.notes where !note.isCompleted {
            guard let handoff = note.handoff, handoff.finishedAt == nil,
                  NoteHandoffs.status(handoff, session: NoteHandoffs.session(for: handoff, in: sessions), now: now) == .finished else { continue }
            store.updateNote(id: note.id) { $0.handoff?.finishedAt = now }
        }
    }

    // MARK: Keyboard

    /// Rows in the order they're drawn.
    /// The notes on screen, top to bottom: arrow keys must not step into Done
    /// notes the list is hiding.
    private var visibleOrder: [IslandNote] { let o = ordered; return o.pending + shownDone(o.done) }

    private func focusComposer() {
        if let open = expandedID, !collapse(open) { return }
        editing = .draft
    }

    /// From the add field (Esc or ↓) into the list, on the first row.
    private func enterList() {
        if selectedID == nil || !store.notes.contains(where: { $0.id == selectedID }) { selectedID = visibleOrder.first?.id }
        editing = .list
    }

    private func moveSelection(_ step: Int) {
        let order = visibleOrder
        guard !order.isEmpty else { return }
        guard let current = selectedID, let index = order.firstIndex(where: { $0.id == current }) else {
            selectedID = step > 0 ? order.first?.id : order.last?.id
            return
        }
        selectedID = order[max(0, min(order.count - 1, index + step))].id
    }

    private func deleteSelected(_ id: UUID) {
        let order = visibleOrder
        if let index = order.firstIndex(where: { $0.id == id }) {
            // The next row takes the selection, or the one above at the end.
            let neighbour = order.indices.contains(index + 1) ? order[index + 1] : (index > 0 ? order[index - 1] : nil)
            selectedID = neighbour?.id
        }
        if let note = store.notes.first(where: { $0.id == id }) { perform(.delete, on: note) }
    }

    /// ↑/↓ select, Return opens, Space ticks, S stars, Esc backs out to the add field.
    private func handleListKey(_ press: KeyPress) -> KeyPress.Result {
        guard editing == .list else { return .ignored }
        island.lastInteraction = Date()
        let selected = selectedID.flatMap { id in store.notes.first { $0.id == id } }
        // ⌘⌫: the Backspace key arrives as U+007F, which matches neither `.delete` nor `.deleteForward`.
        if press.modifiers.contains(.command), ["\u{7F}", "\u{8}"].contains(press.key.character) || press.key == .delete {
            guard let selected else { return .ignored }
            deleteSelected(selected.id)
            return .handled
        }
        switch press.key {
        case .upArrow:
            moveSelection(-1)
        case .downArrow:
            moveSelection(1)
        case .return:
            guard let selected else { return .ignored }
            expand(selected)
        case .space:
            guard let selected else { return .ignored }
            perform(.toggleDone, on: selected)
        case .escape:
            if selectedID != nil { selectedID = nil } else { editing = .draft }
        default:
            guard press.modifiers.isDisjoint(with: [.command, .control, .option]), let selected,
                  press.characters.lowercased() == "s" else { return .ignored }
            perform(.toggleStar, on: selected)
        }
        return .handled
    }

    /// Opens a note in place; the one already open closes first (unless it's asking to be deleted).
    private func expand(_ note: IslandNote) {
        if expandedID == note.id {
            editing = .title(note.id)
            return
        }
        if let open = expandedID, !collapse(open) { return }
        editTitle = note.text
        confirmDeleteID = nil
        withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { expandedID = note.id }
        island.isEditingText = true
        // Focus once the field exists; setting it in this same update does nothing.
        DispatchQueue.main.async { editing = .title(note.id) }
    }

    /// Closes the open note, tidying it. Everything else was saved as it was typed.
    /// A note whose title, body and checklist are all empty asks first; false while it asks.
    @discardableResult
    private func collapse(_ id: UUID) -> Bool {
        guard expandedID == id, let note = store.notes.first(where: { $0.id == id }) else {
            if expandedID == id { expandedID = nil }
            return true
        }
        guard let tidy = Self.tidiedOnClose(note, title: editTitle) else {
            withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { confirmDeleteID = id }
            return false
        }
        store.updateNote(id: id) { $0 = tidy }
        withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
            expandedID = nil
            confirmDeleteID = nil
        }
        if let field = editing, field.belongs(to: id) { editing = nil }
        island.isEditingText = editing?.isText ?? false
        return true
    }

    /// The note as it should be kept when its card closes: an empty title takes
    /// the body's first line, checklist lines left in the body move to the list,
    /// and empty items go. nil when nothing at all is left, so the page can ask.
    static func tidiedOnClose(_ note: IslandNote, title: String) -> IslandNote? {
        var note = note
        var title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let (body, items) = NoteText.extractChecklist(note.body)
        note.checklist = (note.checklist + items).filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        var lines = body.components(separatedBy: "\n")
        if title.isEmpty, let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            title = lines[first].trimmingCharacters(in: .whitespaces)
            lines.remove(at: first)
        }
        if title.isEmpty, let first = note.checklist.first {
            title = first.text
        }
        guard !title.isEmpty else { return nil }
        note.text = title
        note.body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        note.refreshDerived()
        return note
    }
}

/// One note as a soft card: a round check, the title (tap to open it), a line
/// of facts (due, checklist progress, body preview), and a star and menu that
/// show on hover or when the row is selected, the star staying when it's set.

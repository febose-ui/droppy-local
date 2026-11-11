import SwiftUI

/// Notes & to-dos: an add field, then "To do" (starred first) and "Done" as soft
/// cards. Tap a note's text to edit it. The star marks it important; the menu can
/// show a starred note on the closed notch, edit it or delete it. Star and menu
/// show on hover unless the note is starred, so resting rows stay quiet.
struct IslandNotesView: View {
    @ObservedObject var store: DroppyStore
    let island: IslandState

    @State private var draft = ""
    @State private var important = false
    @State private var editingID: UUID?
    @State private var editText = ""
    enum EditingField: Hashable { case draft, note(UUID) }
    @FocusState private var editing: EditingField?
    /// The removal the "Deleted · Undo" bar offers; it goes after `undoBarSeconds`.
    @State private var undoBarID: UUID?
    static let undoBarSeconds: TimeInterval = 5
    /// Snapshots only: open with the bar for the latest removal showing.
    @MainActor static var previewShowsUndo = false

    init(store: DroppyStore, island: IslandState) {
        self.store = store
        self.island = island
        _undoBarID = State(initialValue: Self.previewShowsUndo ? store.noteRemovals.last?.id : nil)
    }

    private var pendingCount: Int { store.notes.filter { !$0.isCompleted }.count }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownNoteID: UUID? { store.pinnedNote?.id }

    /// Pending first, starred ahead of the rest, finished last. Ties keep the order they were added.
    private var orderedNotes: [IslandNote] {
        store.notes.enumerated().sorted { lhs, rhs in
            let (a, b) = (lhs.element, rhs.element)
            if a.isCompleted != b.isCompleted { return !a.isCompleted }
            if a.isImportant != b.isImportant { return a.isImportant }
            return lhs.offset < rhs.offset
        }.map { $0.element }
    }

    private var pending: [IslandNote] { orderedNotes.filter { !$0.isCompleted } }
    private var done: [IslandNote] { orderedNotes.filter(\.isCompleted) }

    var body: some View {
        IslandPageTemplate(
            icon: "note.text",
            iconTint: Color(hex: 0xFBBF24),
            title: "Notes",
            subtitle: "",
            card: { notesCard }
        )
        .tag(pendingCount == 0 ? (store.notes.isEmpty ? "Empty" : "All done") : "\(pendingCount) to do",
             tint: pendingCount == 0 ? Color(hex: "#5FD49A") : DroppyUI.amber)
        .onChange(of: editing) { old, new in
            island.isEditingText = new != nil
            island.lastInteraction = Date()
            // Leaving a note's field saves it. Return and Escape settle the edit first, so this is a no-op then.
            if case .note(let id)? = old { commitEdit(id) }
        }
        .onDisappear {
            if let open = editingID { commitEdit(open) }
            island.isEditingText = false
        }
        .onChange(of: store.noteRemovals.last?.id) { _, latest in
            withAnimation(.snappy(duration: 0.2)) { undoBarID = latest }
            guard let latest else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoBarSeconds) {
                guard undoBarID == latest else { return }
                withAnimation(.easeOut(duration: 0.2)) { undoBarID = nil }
            }
        }
        .background {
            // ⌘Z outside a text field; inside one, the field's own undo wins.
            Button("Undo", action: undo)
                .keyboardShortcut("z", modifiers: .command)
                .disabled(store.noteRemovals.isEmpty || editing != nil)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var undoBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text(store.noteRemovals.last?.label ?? "Deleted")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
            Text("\u{00B7}").foregroundStyle(.white.opacity(0.3))
            Button(action: undo) {
                HStack(spacing: 5) {
                    Text("Undo").font(.system(size: 12, weight: .semibold))
                    Text("\u{2318}Z").font(.system(size: 10.5, weight: .medium).monospaced()).opacity(0.6)
                }
                .foregroundStyle(DroppyUI.amber)
            }
            .buttonStyle(DroppyPressStyle())
            .help("Bring it back (\u{2318}Z)")
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color(hex: 0x1C1C1F), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
        .padding(.bottom, 4)
    }

    private func undo() {
        mutate { _ = store.undoNoteRemoval() }
        island.lastInteraction = Date()
    }

    // MARK: Card

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            composer
            if store.notes.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        section("To do", pending)
                        section("Done", done, trailing: { clearDoneButton })
                    }
                    .padding(.bottom, 6)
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
    }

    @ViewBuilder
    private func section<Trailing: View>(_ title: String, _ notes: [IslandNote],
                                         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("\(notes.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(.white.opacity(0.07), in: Capsule())
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.horizontal, 2)
                ForEach(notes) { note in
                    NoteRow(note: note, isShown: note.id == shownNoteID, isEditing: editingID == note.id,
                            editText: $editText, editing: $editing,
                            canShowInIsland: store.showPinnedNote && note.isImportant && !note.isCompleted,
                            toggleDone: { mutate { store.toggleNoteCompleted(note.id) } },
                            toggleStar: { mutate { store.toggleNoteImportant(note.id) } },
                            showInIsland: { store.pinnedNoteID = note.id },
                            beginEdit: { beginEdit(note) },
                            commit: { commitEdit(note.id) },
                            cancel: cancelEdit,
                            delete: { mutate { store.deleteNote(id: note.id) } })
                }
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(editing == .draft ? Color(hex: 0xFBBF24) : .white.opacity(0.3))

            TextField("", text: $draft, prompt: Text("Add a note or to-do\u{2026}").foregroundStyle(.white.opacity(0.35)))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .focused($editing, equals: .draft)
                .onSubmit(addNote)

            Button { important.toggle() } label: {
                Image(systemName: important ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(important ? DroppyUI.amber : .white.opacity(0.3))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(DroppyPressStyle())
            .help(important ? "Starred: shows in the island" : "Star to show it in the island")

            if !trimmedDraft.isEmpty {
                Button(action: addNote) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AgentInk.onBright)
                        .frame(width: 22, height: 22)
                        .background(Color(hex: 0xFBBF24), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help("Add (Return)")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(.white.opacity(editing == .draft ? 0.07 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(editing == .draft ? Color(hex: 0xFBBF24).opacity(0.45) : .white.opacity(0.06), lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.15), value: editing == .draft)
        .animation(.snappy(duration: 0.18), value: trimmedDraft.isEmpty)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color(hex: 0xFBBF24).opacity(0.8))
            Text("Nothing here yet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text("Type above and press Return. Star a note to keep it on the closed notch.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clearDoneButton: some View {
        Button {
            mutate { store.clearCompletedNotes() }
        } label: {
            Text("Clear")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .buttonStyle(DroppyPressStyle())
        .help("Remove finished notes")
    }

    // MARK: Actions

    /// Note changes animate their rows in and out; typing stays instant.
    private func mutate(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.15), change)
    }

    private func addNote() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }
        mutate { store.addNote(text: text, isImportant: important) }
        draft = ""
        important = false
    }

    private func beginEdit(_ note: IslandNote) {
        if editingID == note.id {
            editing = .note(note.id)
            return
        }
        // Opening another note's text saves the one already open first.
        if let open = editingID { commitEdit(open) }
        editText = note.text
        editingID = note.id
        // Focus once the field exists; setting it in this same update does nothing.
        DispatchQueue.main.async { editing = .note(note.id) }
    }

    /// Saves the open edit. Blank text keeps the old wording, so clearing a field never deletes a note.
    private func commitEdit(_ id: UUID) {
        guard editingID == id else { return }
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            store.updateNote(id: id) { $0.text = text }
        }
        editingID = nil
        editing = nil
    }

    private func cancelEdit() {
        editingID = nil
        editing = nil
    }
}

/// One note as a soft card: a round check, the text (tap to edit), and a star
/// and menu that appear on hover, the star staying when it's set.
private struct NoteRow: View {
    let note: IslandNote
    let isShown: Bool
    let isEditing: Bool
    @Binding var editText: String
    var editing: FocusState<IslandNotesView.EditingField?>.Binding
    let canShowInIsland: Bool
    let toggleDone: () -> Void
    let toggleStar: () -> Void
    let showInIsland: () -> Void
    let beginEdit: () -> Void
    let commit: () -> Void
    let cancel: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: toggleDone) {
                Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(note.isCompleted ? Color(hex: "#5FD49A") : .white.opacity(hovering ? 0.5 : 0.3))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(DroppyPressStyle())
            .help(note.isCompleted ? "Mark as not done" : "Mark as done")

            if isEditing {
                TextField("Note", text: $editText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .focused(editing, equals: .note(note.id))
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text)
                        .font(.system(size: 13))
                        .strikethrough(note.isCompleted, color: .white.opacity(0.35))
                        .foregroundStyle(.white.opacity(note.isCompleted ? 0.4 : 0.95))
                        .lineLimit(2)
                    if isShown {
                        Label("On the closed notch", systemImage: "pin.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color(hex: 0xFBBF24).opacity(0.85))
                            .labelStyle(.titleAndIcon)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginEdit)
            }

            if note.isImportant || hovering {
                Button(action: toggleStar) {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(.system(size: 12))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : .white.opacity(0.4))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(DroppyPressStyle())
                .help(note.isImportant ? "Unstar" : "Star")
            }

            Menu {
                Button("Edit", action: beginEdit)
                if canShowInIsland, !isShown { Button("Show on the closed notch", action: showInIsland) }
                Divider()
                Button("Delete", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering || isEditing ? 1 : 0)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isShown ? Color(hex: 0xFBBF24).opacity(0.07) : .white.opacity(hovering ? 0.07 : (note.isCompleted ? 0.02 : 0.045)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isShown ? Color(hex: 0xFBBF24).opacity(0.25) : .white.opacity(note.isCompleted ? 0.03 : 0.06), lineWidth: 1)
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}


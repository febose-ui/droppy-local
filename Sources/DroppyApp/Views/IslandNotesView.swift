import SwiftUI

/// Notes & to-dos on one card: a quick-add field, then every note. Pending notes come
/// first (starred ahead of the rest) and finished ones last. Tap a note's text to edit
/// it. The star marks a note important; the ellipsis menu can show a starred note in
/// the compact island, edit it or delete it. The highlighted row is the one the island shows.
struct IslandNotesView: View {
    @ObservedObject var store: DroppyStore
    let island: IslandState

    @State private var draft = ""
    @State private var important = false
    @State private var editingID: UUID?
    @State private var editText = ""
    private enum EditingField: Hashable { case draft, note(UUID) }
    @FocusState private var editing: EditingField?

    private var pendingCount: Int { store.notes.filter { !$0.isCompleted }.count }
    private var doneCount: Int { store.notes.count - pendingCount }
    private var starredPendingCount: Int { store.starredNotes.filter { !$0.isCompleted }.count }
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

    var body: some View {
        IslandPageTemplate(
            icon: "note.text",
            iconTint: Color(hex: 0xFBBF24),
            title: "Notes & To-Dos",
            subtitle: "\(pendingCount) to do \u{00B7} \(starredPendingCount) starred",
            trailingHeader: { clearDoneButton },
            card: { notesCard }
        )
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
    }

    // MARK: Card

    private var notesCard: some View {
        VStack(spacing: 8) {
            composer
            if store.notes.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(orderedNotes) { note in
                            noteRow(note, shownID: shownNoteID)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var composer: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(DroppyUI.textTertiary)

            TextField("Add a note or to-do…", text: $draft)
                .textFieldStyle(.plain)
                .font(DroppyUI.font(10.5))
                .focused($editing, equals: .draft)
                .onSubmit(addNote)

            Button { important.toggle() } label: {
                Image(systemName: important ? "star.fill" : "star")
                    .font(.system(size: 9.5))
                    .foregroundStyle(important ? DroppyUI.amber : DroppyUI.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(DroppyPressStyle())
            .help(important ? "Starred: shows in the island" : "Star to show it in the island")

            Button(action: addNote) {
                Text("Add")
                    .font(DroppyUI.font(9, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        store.accentColor.opacity(trimmedDraft.isEmpty ? 0.25 : 0.85),
                        in: Capsule()
                    )
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(trimmedDraft.isEmpty)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(editing == .draft ? 0.08 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(store.accentColor.opacity(editing == .draft ? 0.5 : 0), lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.15), value: editing == .draft)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            Image(systemName: "square.and.pencil")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Color(hex: 0xFBBF24).opacity(0.8))
            Text("No notes yet")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white)
            Text("Type above and press Return")
                .font(DroppyUI.font(9))
                .foregroundStyle(DroppyUI.textTertiary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var clearDoneButton: some View {
        if doneCount > 0 {
            Button {
                mutate { store.clearCompletedNotes() }
            } label: {
                Text("Clear \(doneCount) done")
                    .font(DroppyUI.font(8, .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        }
    }

    // MARK: Rows

    private func noteRow(_ note: IslandNote, shownID: UUID?) -> some View {
        let isShown = note.id == shownID
        let isEditing = editingID == note.id

        return HStack(spacing: 8) {
            Button {
                mutate { store.toggleNoteCompleted(note.id) }
            } label: {
                Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(note.isCompleted ? DroppyUI.mint : DroppyUI.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(DroppyPressStyle())

            if isEditing {
                TextField("Note", text: $editText)
                    .textFieldStyle(.plain)
                    .font(DroppyUI.font(9.5))
                    .foregroundStyle(.white)
                    .focused($editing, equals: .note(note.id))
                    .onSubmit { commitEdit(note.id) }
                    .onExitCommand { cancelEdit() }
            } else {
                Text(note.text)
                    .font(DroppyUI.font(9.5))
                    .strikethrough(note.isCompleted)
                    .foregroundStyle(note.isCompleted ? DroppyUI.textTertiary : Color.white)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { beginEdit(note) }
            }

            if isShown {
                Image(systemName: "pin.fill")
                    .font(.system(size: 7.5))
                    .foregroundStyle(Color(hex: 0xFBBF24))
                    .help("Shown in the island")
            }

            Button {
                mutate { store.toggleNoteImportant(note.id) }
            } label: {
                Image(systemName: note.isImportant ? "star.fill" : "star")
                    .font(.system(size: 9))
                    .foregroundStyle(note.isImportant ? DroppyUI.amber : DroppyUI.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(DroppyPressStyle())

            Menu {
                Button("Edit") { beginEdit(note) }
                if store.showPinnedNote, note.isImportant, !note.isCompleted, !isShown {
                    Button("Show in island") { store.pinnedNoteID = note.id }
                }
                Divider()
                Button("Delete", role: .destructive) {
                    mutate { store.deleteNote(id: note.id) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .frame(width: 18, height: 18)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .modifier(HoverRowStyle(base: isShown ? 0.07 : 0.035))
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

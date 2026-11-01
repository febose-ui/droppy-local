import SwiftUI

struct IslandNotesView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var island: IslandState
    @State private var draft = ""
    @State private var important = false
    private enum EditingField: Hashable { case draft, note(UUID) }
    @FocusState private var editing: EditingField?

    private var orderedIDs: [UUID] {
        store.notes.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            if $0.isImportant != $1.isImportant { return $0.isImportant }
            return false
        }.map(\.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notes & to-dos")
                        .font(DroppyUI.font(16, .semibold))
                        .tracking(-0.4)
                    Text("Clear your head. Keep what matters.")
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer()
                TagPill(text: "\(store.notes.filter { !$0.isCompleted }.count) to do", tint: store.accentColor)
            }
            .padding(.bottom, 4)
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(DroppyUI.textTertiary)
                TextField("Add a note or to-do…", text: $draft)
                    .textFieldStyle(.plain)
                    .font(DroppyUI.font(12))
                    .focused($editing, equals: .draft)
                    .onSubmit(addNote)
                    .accessibilityLabel("New note or to-do")
                Button { important.toggle() } label: {
                    Image(systemName: important ? "star.fill" : "star")
                        .foregroundStyle(important ? DroppyUI.amber : DroppyUI.textSecondary)
                        .frame(width: 26, height: 28)
                }
                .help("Mark new note as important")
                .accessibilityLabel("Mark new note as important")
                Button(action: addNote) {
                    Text("Add")
                        .font(DroppyUI.font(10, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(store.accentColor.opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.20 : 0.75), in: RoundedRectangle(cornerRadius: 8))
                        .modifier(HoverSheen(radius: 8, amount: 0.10))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Add note")
                .accessibilityLabel("Add note")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(editing != nil ? store.accentColor.opacity(0.55) : DroppyUI.stroke, lineWidth: 1)
            }

            if store.notes.isEmpty {
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(store.accentColor)
                    Text("A little room to think")
                        .font(DroppyUI.font(13, .medium))
                    Text("Add your first thought above. Star it to keep it beside the notch.")
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 270)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(orderedIDs, id: \.self) { id in
                            noteRow(id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(DroppyUI.text)
        .buttonStyle(DroppyPressStyle())
        .onChange(of: editing) { _, value in
            island.isEditingNotes = value != nil
            island.lastInteraction = Date()
        }
        .onDisappear { island.isEditingNotes = false }
    }

    @ViewBuilder
    private func noteRow(_ id: UUID) -> some View {
        if let note = store.notes.first(where: { $0.id == id }) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        store.updateNote(id: id) { $0.isCompleted.toggle() }
                    }
                } label: {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(note.isCompleted ? DroppyUI.mint : DroppyUI.textSecondary)
                        .frame(width: 24, height: 30)
                }
                .accessibilityLabel(note.isCompleted ? "Mark incomplete" : "Complete to-do")
                VStack(alignment: .leading, spacing: 4) {
                    if store.pinnedNote?.id == note.id {
                        Text("PINNED TO ISLAND")
                            .font(DroppyUI.font(7, .semibold))
                            .tracking(1)
                            .foregroundStyle(store.accentColor)
                    }
                    TextField("Note", text: Binding(
                        get: { store.notes.first(where: { $0.id == id })?.text ?? "" },
                        set: { text in store.updateNote(id: id) { $0.text = text } }
                    ))
                        .textFieldStyle(.plain)
                        .font(DroppyUI.font(12))
                        .strikethrough(note.isCompleted)
                        .foregroundStyle(note.isCompleted ? DroppyUI.textTertiary : DroppyUI.text)
                        .focused($editing, equals: .note(id))
                }
                if note.isImportant && !note.isCompleted {
                    Button { store.pinnedNoteID = note.id } label: {
                        Image(systemName: store.pinnedNote?.id == note.id ? "pin.fill" : "pin")
                            .symbolEffect(.bounce, value: store.pinnedNote?.id == note.id)
                            .font(.system(size: 10))
                            .foregroundStyle(store.pinnedNote?.id == note.id ? store.accentColor : DroppyUI.textTertiary)
                            .frame(width: 23, height: 28)
                    }
                    .accessibilityLabel("Pin note to island")
                    .help("Show this note beside the notch")
                }
                Button { store.updateNote(id: id) { $0.isImportant.toggle() } } label: {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .symbolEffect(.bounce, value: note.isImportant)
                        .font(.system(size: 11))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : DroppyUI.textTertiary)
                        .frame(width: 23, height: 28)
                }
                .accessibilityLabel("Toggle important")
                .help("Star to keep this note beside the notch")
                Menu {
                    Button("Delete note", role: .destructive) {
                        withAnimation(.easeOut(duration: 0.2)) { store.deleteNote(id: id) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(width: 22, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Note actions")
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 50)
            .background(store.pinnedNote?.id == note.id ? store.accentColor.opacity(0.07) : .clear,
                        in: RoundedRectangle(cornerRadius: 12))
            .modifier(HoverRowStyle(base: 0.025, hover: 0.06, radius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(store.pinnedNote?.id == note.id ? store.accentColor.opacity(0.2) : DroppyUI.stroke.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private func addNote() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            store.notes.append(IslandNote(text: text, isImportant: important))
        }
        draft = ""
        important = false
        island.lastInteraction = Date()
    }
}

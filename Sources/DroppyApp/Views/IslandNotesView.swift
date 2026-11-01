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
        IslandPageTemplate(
            icon: "note.text",
            iconTint: Color(hex: 0xFBBF24),
            title: "Notes & To-Dos",
            subtitle: "\(store.notes.filter { !$0.isCompleted }.count) pending \u{00B7} \(store.starredNotes.count) starred",
            trailingHeader: {
                TagPill(text: "\(store.notes.filter { !$0.isCompleted }.count) to do", tint: Color(hex: 0xFBBF24))
            },
            hero: {
                VStack(spacing: 8) {
                    // Quick Note Composer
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
                                .frame(width: 22, height: 22)
                        }

                        Button(action: addNote) {
                            Text("Add")
                                .font(DroppyUI.font(9, .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    store.accentColor.opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.25 : 0.85),
                                    in: Capsule()
                                )
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                    // Pinned / Active Note Spotlight
                    if let pinned = store.pinnedNote {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5))
                                    .foregroundStyle(Color(hex: 0xFBBF24))
                                Text("PINNED NOTE")
                                    .font(DroppyUI.font(7, .bold))
                                    .tracking(0.7)
                                    .foregroundStyle(Color(hex: 0xFBBF24))
                            }
                            Text(pinned.text)
                                .font(DroppyUI.font(10, .medium))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0xFBBF24).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 3) {
                            Spacer(minLength: 0)
                            Text("Star any note to pin it here")
                                .font(DroppyUI.font(9))
                                .foregroundStyle(DroppyUI.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                if store.notes.isEmpty {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(Color(hex: 0xFBBF24).opacity(0.8))
                        Text("No notes saved")
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(.white)
                        Text("Add your thoughts or to-dos in the field above")
                            .font(DroppyUI.font(9))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 5) {
                            ForEach(orderedIDs, id: \.self) { id in
                                noteRow(id)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        )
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
                    store.toggleNoteCompleted(id)
                } label: {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(note.isCompleted ? DroppyUI.mint : DroppyUI.textTertiary)
                }
                .buttonStyle(DroppyPressStyle())

                Text(note.text)
                    .font(DroppyUI.font(9.5))
                    .strikethrough(note.isCompleted)
                    .foregroundStyle(note.isCompleted ? DroppyUI.textTertiary : .white)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    store.toggleNoteImportant(id)
                } label: {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(.system(size: 9))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : DroppyUI.textTertiary)
                }
                .buttonStyle(DroppyPressStyle())

                Button {
                    store.deleteNote(id: id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                .buttonStyle(DroppyPressStyle())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func addNote() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.addNote(text: text, isImportant: important)
        draft = ""
        important = false
    }
}

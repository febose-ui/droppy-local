import SwiftUI

/// A note opened in place: the title line, a body that takes any number of
/// lines, and a checklist. Typing "- [ ] milk" and Return in the body makes it
/// a checklist item. Everything saves as it changes; Esc closes the card.
struct NoteEditorCard: View {
    let note: IslandNote
    @Binding var title: String
    var focus: FocusState<IslandNotesView.EditingField?>.Binding
    let confirmingDelete: Bool
    let update: ((inout IslandNote) -> Void) -> Void
    let close: () -> Void
    let toggleDone: () -> Void
    let toggleStar: () -> Void
    let confirmDelete: () -> Void
    let keepNote: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow
    @State private var body_: String
    @State private var hoveredItem: UUID?
    private var clockNow: Date { snapshotNow ?? Date() }

    /// The body starts from the saved note rather than an empty `@State`
    /// filled in `onAppear`, so opening a note never flashes its placeholder
    /// for a frame before the text appears.
    init(note: IslandNote,
         title: Binding<String>,
         focus: FocusState<IslandNotesView.EditingField?>.Binding,
         confirmingDelete: Bool,
         update: @escaping ((inout IslandNote) -> Void) -> Void,
         close: @escaping () -> Void,
         toggleDone: @escaping () -> Void,
         toggleStar: @escaping () -> Void,
         confirmDelete: @escaping () -> Void,
         keepNote: @escaping () -> Void) {
        self.note = note
        _title = title
        self.focus = focus
        self.confirmingDelete = confirmingDelete
        self.update = update
        self.close = close
        self.toggleDone = toggleDone
        self.toggleStar = toggleStar
        self.confirmDelete = confirmDelete
        self.keepNote = keepNote
        _body_ = State(initialValue: note.body)
    }

    /// The focused field, read through the parent's `@FocusState` so the card
    /// can show where typing is going. `focus.wrappedValue` is the same value
    /// the fields below bind to; nothing here changes focus by reading it.
    private var focusedField: IslandNotesView.EditingField? { focus.wrappedValue }
    private var cardFocused: Bool { focusedField?.belongs(to: note.id) ?? false }
    private var bodyFocused: Bool { focusedField == .body(note.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button(action: toggleDone) {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(note.isCompleted ? DroppyUI.success : .white.opacity(0.4))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.doneToggle(isDone: note.isCompleted, subject: title))
                TextField(L10n.s("Title"), text: $title, prompt: Text(L10n.s("Title")).foregroundStyle(.white.opacity(0.3)))
                    .textFieldStyle(.plain)
                    .font(DroppyUI.titleFont(.semibold))
                    .frame(height: DroppyUI.scaled(18))
                    .foregroundStyle(.white)
                    .focused(focus, equals: .title(note.id))
                    .onSubmit { focus.wrappedValue = .body(note.id) }
                    .onExitCommand(perform: escape)
                    .accessibilityLabel(L10n.s("Title"))
                Button(action: toggleStar) {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(.system(size: 12))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : .white.opacity(0.4))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.starToggle(isStarred: note.isImportant, subject: title))
                .accessibilityAddTraits(note.isImportant ? .isSelected : [])
                Button(action: close) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Close note"))
                .help(L10n.s("Close (Esc)"))
            }

            ZStack(alignment: .topLeading) {
                // Deep obsidian recessed well that subtly lifts while focused.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(bodyFocused ? 0.42 : 0.30))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(bodyFocused ? 0.16 : 0.07), lineWidth: 0.5)
                    }
                    .allowsHitTesting(false)
                if body_.isEmpty {
                    Text(L10n.s("Notes\u{2026}  (\u{201C}- [ ] item\u{201D} makes a checklist line)"))
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(.white.opacity(0.28))
                        .lineLimit(2)
                        .padding(.leading, 6)
                        .padding(.top, 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $body_)
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(.white.opacity(0.88))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused(focus, equals: .body(note.id))
                    .onExitCommand(perform: escape)
                    .accessibilityLabel(L10n.s("Note body"))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
            // Kept compact so the checklist and the Save/Add-item row stay above
            // the bottom scroll fade when a note opens; longer text scrolls inside.
            .frame(minHeight: 30, maxHeight: 52)
            .padding(.leading, 36)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: bodyFocused)

            if !note.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(note.checklist) { item in checklistRow(item) }
                }
                .padding(.leading, 36)
            }

            if !note.attachments.isEmpty {
                FlowChips(spacing: 6) {
                    ForEach(note.attachments) { attachment in
                        AttachmentChip(attachment: attachment, onRemove: {
                            update { $0.attachments.removeAll { $0.id == attachment.id } }
                        })
                    }
                }
                .padding(.leading, 36)
            }

            HStack(spacing: 10) {
                Button(action: addItem) {
                    Label(L10n.s("Add item"), systemImage: "plus")
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                if !note.isCompleted, let label = NoteDue.label(note, now: clockNow) { DueChip(label: label, urgency: NoteDue.urgency(note, now: clockNow)) }
                if !note.checklist.isEmpty {
                    Text(L10n.f("%lld/%lld done", note.checklistDone, note.checklist.count))
                        .font(DroppyUI.bodyFont(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 6)
                Text(L10n.s("Saved \u{00B7} Esc to close"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.white.opacity(0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(-1)
            }
            .padding(.leading, 36)

            if confirmingDelete {
                deleteBar
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: 12)
        .overlay {
            if cardFocused {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DroppyUI.amber.opacity(0.55), lineWidth: 0.75)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: cardFocused)
        .onAppear { body_ = note.body }
        .onChange(of: body_) { _, text in
            let (rest, items) = NoteText.extractChecklist(text, completeLinesOnly: true)
            if !items.isEmpty {
                body_ = rest
                update { $0.body = rest; $0.checklist += items }
            } else if text != note.body {
                update { $0.body = text }
            }
        }
        .onChange(of: note.body) { _, saved in
            if saved != body_ { body_ = saved }
        }
    }

    private func checklistRow(_ item: ChecklistItem) -> some View {
        HStack(spacing: 8) {
            Button {
                update { note in
                    if let i = note.checklist.firstIndex(where: { $0.id == item.id }) { note.checklist[i].done.toggle() }
                }
            } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(item.done ? DroppyUI.success : .white.opacity(0.36))
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.doneToggle(isDone: item.done, subject: item.text))
            TextField(L10n.s("Item"), text: Binding(
                get: { note.checklist.first { $0.id == item.id }?.text ?? "" },
                set: { text in update { note in if let i = note.checklist.firstIndex(where: { $0.id == item.id }) { note.checklist[i].text = text } } }
            ), prompt: Text(L10n.s("Item")).foregroundStyle(.white.opacity(0.25)))
            .textFieldStyle(.plain)
            .font(DroppyUI.emphasisFont())
            .frame(height: DroppyUI.scaled(15))
            .strikethrough(item.done, color: .white.opacity(0.3))
            .foregroundStyle(.white.opacity(item.done ? 0.4 : 0.85))
            .focused(focus, equals: .item(item.id))
            .onSubmit { addItem(after: item.id) }
            .onExitCommand(perform: escape)
            .accessibilityLabel(item.text.isEmpty ? L10n.s("Item") : item.text)
            .accessibilityValue(item.done ? L10n.s("Done") : "")
            .accessibilityAction(named: L10n.s("Remove checklist item")) {
                update { $0.checklist.removeAll { $0.id == item.id } }
            }
            // The remove slot keeps its width so hovering never reflows the
            // row; an invisible control also leaves the accessibility tree.
            Button {
                update { $0.checklist.removeAll { $0.id == item.id } }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .opacity(hoveredItem == item.id ? 1 : 0)
            .allowsHitTesting(hoveredItem == item.id)
            .accessibilityHidden(hoveredItem != item.id)
            .accessibilityLabel(L10n.s("Remove checklist item"))
            .help(L10n.s("Remove item"))
        }
        .frame(height: 22)
        .onHover { hoveredItem = $0 ? item.id : (hoveredItem == item.id ? nil : hoveredItem) }
    }

    private var deleteBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(DroppyUI.danger)
            Text(L10n.s("Delete this note?"))
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
            Button(L10n.s("Keep"), action: keepNote)
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(.white.opacity(0.7))
                .frame(height: 26)
                .contentShape(Rectangle())
            Button(action: confirmDelete) {
                Text(L10n.s("Delete"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(DroppyUI.Palette.editorRed, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DroppyUI.Palette.editorRed.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// Esc closes and saves the note, except while it is asking to be deleted:
    /// there Esc answers the question with Keep instead of asking it again.
    private func escape() {
        if confirmingDelete { keepNote() } else { close() }
    }

    private func addItem() { addItem(after: nil) }

    private func addItem(after id: UUID?) {
        let item = ChecklistItem(text: "")
        update { note in
            if let id, let i = note.checklist.firstIndex(where: { $0.id == id }) {
                note.checklist.insert(item, at: i + 1)
            } else {
                note.checklist.append(item)
            }
        }
        DispatchQueue.main.async { focus.wrappedValue = .item(item.id) }
    }
}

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

    @State private var body_: String = ""
    @State private var hoveredItem: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: toggleDone) {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(note.isCompleted ? Color(hex: "#5FD49A") : .white.opacity(0.4))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(DroppyPressStyle())
                TextField("Title", text: $title, prompt: Text("Title").foregroundStyle(.white.opacity(0.3)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .focused(focus, equals: .title(note.id))
                    .onSubmit { focus.wrappedValue = .body(note.id) }
                    .onExitCommand(perform: close)
                Button(action: toggleStar) {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(.system(size: 12))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : .white.opacity(0.4))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(DroppyPressStyle())
                Button(action: close) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(DroppyPressStyle())
                .help("Close (Esc)")
            }

            ZStack(alignment: .topLeading) {
                if body_.isEmpty {
                    Text("Notes\u{2026}  (\u{201C}- [ ] item\u{201D} makes a checklist line)")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.28))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $body_)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.88))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused(focus, equals: .body(note.id))
                    .onExitCommand(perform: close)
            }
            .frame(minHeight: 36, maxHeight: 92)
            .padding(.leading, 21)

            if !note.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(note.checklist) { item in checklistRow(item) }
                }
                .padding(.leading, 23)
            }

            HStack(spacing: 10) {
                Button(action: addItem) {
                    Label("Add item", systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(DroppyPressStyle())
                if !note.isCompleted, let label = NoteDue.label(note) { DueChip(label: label, urgency: NoteDue.urgency(note)) }
                if !note.checklist.isEmpty {
                    Text("\(note.checklistDone)/\(note.checklist.count) done")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 0)
                Text("Saved \u{00B7} Esc to close")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .padding(.leading, 26)

            if confirmingDelete { deleteBar }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DroppyUI.amber.opacity(0.35), lineWidth: 1)
        }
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
                Image(systemName: item.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(item.done ? Color(hex: "#5FD49A") : .white.opacity(0.4))
            }
            .buttonStyle(DroppyPressStyle())
            TextField("Item", text: Binding(
                get: { note.checklist.first { $0.id == item.id }?.text ?? "" },
                set: { text in update { note in if let i = note.checklist.firstIndex(where: { $0.id == item.id }) { note.checklist[i].text = text } } }
            ), prompt: Text("Item").foregroundStyle(.white.opacity(0.25)))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .strikethrough(item.done, color: .white.opacity(0.3))
            .foregroundStyle(.white.opacity(item.done ? 0.4 : 0.85))
            .focused(focus, equals: .item(item.id))
            .onSubmit { addItem(after: item.id) }
            .onExitCommand(perform: close)
            if hoveredItem == item.id {
                Button {
                    update { $0.checklist.removeAll { $0.id == item.id } }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                }
                .buttonStyle(DroppyPressStyle())
                .help("Remove item")
            }
        }
        .frame(height: 22)
        .onHover { hoveredItem = $0 ? item.id : (hoveredItem == item.id ? nil : hoveredItem) }
    }

    private var deleteBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Color(hex: "#FF6B6B"))
            Text("Delete this note?")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
            Button("Keep", action: keepNote)
                .buttonStyle(DroppyPressStyle())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            Button(action: confirmDelete) {
                Text("Delete")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Color(hex: "#E5484D"), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(hex: "#E5484D").opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

extension NoteText {
    /// Moves "- [ ] milk" / "- [x] eggs" lines (also "* [ ]" and "[ ]") out of
    /// the text into checklist items. With `completeLinesOnly`, a line still
    /// being typed (no newline after it yet) stays.
    static func extractChecklist(_ text: String, completeLinesOnly: Bool = false) -> (text: String, items: [ChecklistItem]) {
        var lines = text.components(separatedBy: "\n")
        let last = completeLinesOnly ? lines.count - 1 : lines.count
        var items: [ChecklistItem] = []
        var kept: [String] = []
        for (index, line) in lines.enumerated() {
            if index < last, let item = checklistItem(line) { items.append(item) } else { kept.append(line) }
        }
        guard !items.isEmpty else { return (text, []) }
        lines = kept
        return (lines.joined(separator: "\n"), items)
    }

    static func checklistItem(_ line: String) -> ChecklistItem? {
        let pattern = #"^\s*(?:[-*]\s*)?\[( |x|X)\]\s*(.+?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let mark = Range(match.range(at: 1), in: line), let text = Range(match.range(at: 2), in: line) else { return nil }
        return ChecklistItem(text: String(line[text]), done: line[mark] != " ")
    }
}

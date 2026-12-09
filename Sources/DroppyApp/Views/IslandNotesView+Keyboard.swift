import SwiftUI
import UniformTypeIdentifiers

extension IslandNotesView {
    // MARK: Keyboard

    /// Rows in the order they're drawn.
    /// The notes on screen, top to bottom: arrow keys must not step into Done
    /// notes the list is hiding.
    var visibleOrder: [IslandNote] { let o = ordered; return o.pending + shownDone(o.done) }

    func focusComposer() {
        if let open = expandedID, !collapse(open) { return }
        editing = .draft
    }

    /// From the add field (Esc or ↓) into the list, on the first row.
    func enterList() {
        if selectedID == nil || !store.notes.contains(where: { $0.id == selectedID }) { selectedID = visibleOrder.first?.id }
        editing = .list
    }

    func moveSelection(_ step: Int) {
        let order = visibleOrder
        guard !order.isEmpty else { return }
        guard let current = selectedID, let index = order.firstIndex(where: { $0.id == current }) else {
            selectedID = step > 0 ? order.first?.id : order.last?.id
            return
        }
        selectedID = order[max(0, min(order.count - 1, index + step))].id
    }

    func deleteSelected(_ id: UUID) {
        let order = visibleOrder
        if let index = order.firstIndex(where: { $0.id == id }) {
            // The next row takes the selection, or the one above at the end.
            let neighbour = order.indices.contains(index + 1) ? order[index + 1] : (index > 0 ? order[index - 1] : nil)
            selectedID = neighbour?.id
        }
        if let note = store.notes.first(where: { $0.id == id }) { perform(.delete, on: note) }
    }

    /// ↑/↓ select, Return opens, Space ticks, S stars, Esc backs out to the add field.
    func handleListKey(_ press: KeyPress) -> KeyPress.Result {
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
    func expand(_ note: IslandNote) {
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
    func collapse(_ id: UUID) -> Bool {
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

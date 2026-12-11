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
    @State private var body_: String
    @State private var hoveredItem: UUID?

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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: toggleDone) {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(note.isCompleted ? Color(hex: "#5FD49A") : .white.opacity(0.4))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.doneToggle(isDone: note.isCompleted, subject: title))
                TextField(L10n.s("Title"), text: $title, prompt: Text(L10n.s("Title")).foregroundStyle(.white.opacity(0.3)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .semibold))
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
                // A field surface that lifts while the body has the keyboard,
                // so focus is visible without a border around the whole card.
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.white.opacity(bodyFocused ? 0.065 : 0.03))
                    .allowsHitTesting(false)
                if body_.isEmpty {
                    Text(L10n.s("Notes\u{2026}  (\u{201C}- [ ] item\u{201D} makes a checklist line)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.28))
                        .lineLimit(2)
                        .padding(.leading, 6)
                        .padding(.top, 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $body_)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.88))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused(focus, equals: .body(note.id))
                    .onExitCommand(perform: escape)
                    .accessibilityLabel(L10n.s("Note body"))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
            }
            // Kept short so the checklist and the Save/Add-item row stay inside
            // the island's fixed page height when a note opens; a long body
            // scrolls inside this field rather than clipping the card.
            .frame(minHeight: 34, maxHeight: 68)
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
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                if !note.isCompleted, let label = NoteDue.label(note) { DueChip(label: label, urgency: NoteDue.urgency(note)) }
                if !note.checklist.isEmpty {
                    Text(L10n.f("%lld/%lld done", note.checklistDone, note.checklist.count))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 6)
                Text(L10n.s("Saved \u{00B7} Esc to close"))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(-1)
            }
            .padding(.leading, 36)

            if confirmingDelete {
                deleteBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DroppyUI.amber.opacity(cardFocused ? 0.55 : 0.35), lineWidth: 1)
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
                Image(systemName: item.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(item.done ? Color(hex: "#5FD49A") : .white.opacity(0.4))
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
            .font(.system(size: 12))
            .strikethrough(item.done, color: .white.opacity(0.3))
            .foregroundStyle(.white.opacity(item.done ? 0.4 : 0.85))
            .focused(focus, equals: .item(item.id))
            .onSubmit { addItem(after: item.id) }
            .onExitCommand(perform: escape)
            .accessibilityLabel(item.text.isEmpty ? L10n.s("Item") : item.text)
            .accessibilityValue(item.done ? L10n.s("Done") : "")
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
        .frame(height: 24)
        .onHover { hoveredItem = $0 ? item.id : (hoveredItem == item.id ? nil : hoveredItem) }
    }

    private var deleteBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Color(hex: "#FF6B6B"))
            Text(L10n.s("Delete this note?"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
            Button(L10n.s("Keep"), action: keepNote)
                .buttonStyle(DroppyPressStyle())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .frame(height: 26)
                .contentShape(Rectangle())
            Button(action: confirmDelete) {
                Text(L10n.s("Delete"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color(hex: "#E5484D"), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(hex: "#E5484D").opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

    private static let checklistRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*]\s*)?\[( |x|X)\]\s*(.+?)\s*$"#)

    static func checklistItem(_ line: String) -> ChecklistItem? {
        guard line.contains("["), line.contains("]"),
              let match = checklistRegex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
              let mark = Range(match.range(at: 1), in: line), let text = Range(match.range(at: 2), in: line) else { return nil }
        return ChecklistItem(text: String(line[text]), done: line[mark] != " ")
    }
}

/// A link (its domain; opens on click), a file (its name; shows it in Finder)
/// or a snippet (copies it). With `onRemove`, an × takes it off the note.
struct AttachmentChip: View {
    let attachment: NoteAttachment
    var onRemove: (() -> Void)?
    @State private var hovering = false

    private var symbol: String {
        switch attachment.kind {
        case .link: "link"
        case .file: "doc"
        case .text: "text.quote"
        }
    }

    private var title: String {
        switch attachment.kind {
        case .link: attachment.domain ?? attachment.url?.absoluteString ?? L10n.s("Link")
        case .file: attachment.url?.lastPathComponent ?? L10n.s("File")
        case .text: String((attachment.text ?? "").prefix(24))
        }
    }

    /// The chip is one short line inside a wrapping layout. Its remove control
    /// takes 20 pt of the 160 pt budget, so the name itself is shortened to a
    /// fixed 20 characters; the full name stays in the tooltip.
    private var displayTitle: String {
        let value = title
        let limit = 20
        guard value.count > limit else { return value }
        let head = value.prefix(10)
        let tail = value.suffix(limit - head.count - 1)
        return "\(head)\u{2026}\(tail)"
    }

    private var missing: Bool { attachment.kind == .file && attachment.resolvedFileURL() == nil }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: missing ? "questionmark.folder" : symbol).font(.system(size: 9, weight: .semibold))
                    Text(missing ? L10n.f("%@ \u{00B7} missing", displayTitle) : displayTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(Color(hex: "#7CC4FA").opacity(missing ? 0.45 : 0.95))
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(help)
            .help(help)
            if let onRemove {
                // Always in the chip, quiet until hovered: an empty reserved
                // tail would read as a mistake, and inserting it on hover
                // would reflow every chip after it.
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .opacity(hovering ? 1 : 0.45)
                .accessibilityLabel(L10n.s("Remove attachment"))
                .help(L10n.s("Remove from the note"))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 20)
        .frame(maxWidth: 160, alignment: .leading)
        .background(Color(hex: "#7CC4FA").opacity(0.1), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hovering = $0 }
    }

    private var help: String {
        switch attachment.kind {
        case .link:
            if let url = attachment.url, let provider = MeetingLinks.provider(for: url) {
                L10n.f("Join %@ meeting", provider)
            } else {
                L10n.f("Open %@", attachment.url?.absoluteString ?? "")
            }
        case .file: missing ? L10n.s("This file has moved or been deleted") : L10n.f("Show %@ in Finder", attachment.url?.lastPathComponent ?? L10n.s("it"))
        case .text: L10n.s("Copy the text")
        }
    }

    private func open() {
        switch attachment.kind {
        case .link:
            if let url = attachment.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                NSWorkspace.shared.open(url)
            }
        case .file:
            guard let url = attachment.resolvedFileURL() else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            if scoped { url.stopAccessingSecurityScopedResource() }
        case .text:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(attachment.text ?? "", forType: .string)
        }
    }
}

/// Lays chips out in rows that wrap.
struct FlowChips: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

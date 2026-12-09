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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: toggleDone) {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(note.isCompleted ? DroppyUI.success : DroppyUI.whiteForeground(0.4))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.doneToggle(isDone: note.isCompleted, subject: title))
                TextField(L10n.s("Title"), text: $title, prompt: Text(L10n.s("Title")).foregroundStyle(DroppyUI.whitePlaceholder(0.3)))
                    .textFieldStyle(.plain)
                    .font(DroppyUI.titleFont(.semibold))
                    .foregroundStyle(.white)
                    .focused(focus, equals: .title(note.id))
                    .onSubmit { focus.wrappedValue = .body(note.id) }
                    .onExitCommand(perform: close)
                Button(action: toggleStar) {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : DroppyUI.whiteForeground(0.4))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.starToggle(isStarred: note.isImportant, subject: title))
                .accessibilityAddTraits(note.isImportant ? .isSelected : [])
                Button(action: close) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DroppyUI.whiteForeground(0.5))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Close note"))
                .help(L10n.s("Close (Esc)"))
            }

            ZStack(alignment: .topLeading) {
                if body_.isEmpty {
                    Text(L10n.s("Notes\u{2026}  (\u{201C}- [ ] item\u{201D} makes a checklist line)"))
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(DroppyUI.whitePlaceholder(0.28))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $body_)
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.88))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused(focus, equals: .body(note.id))
                    .onExitCommand(perform: close)
                    .accessibilityLabel(L10n.s("Note body"))
            }
            // Kept short so the checklist and the Save/Add-item row stay
            // inside the island's fixed page height when a note opens.
            .frame(minHeight: 32, maxHeight: 64)
            .padding(.leading, 21)

            if !note.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(note.checklist) { item in checklistRow(item) }
                }
                .padding(.leading, 23)
            }

            if !note.attachments.isEmpty {
                FlowChips(spacing: 6) {
                    ForEach(note.attachments) { attachment in
                        AttachmentChip(attachment: attachment, onRemove: {
                            update { $0.attachments.removeAll { $0.id == attachment.id } }
                        })
                    }
                }
                .padding(.leading, 26)
            }

            HStack(spacing: 10) {
                Button(action: addItem) {
                    Label(L10n.s("Add item"), systemImage: "plus")
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.whiteForeground(0.55))
                }
                .buttonStyle(DroppyPressStyle())
                if !note.isCompleted, let label = NoteDue.label(note) { DueChip(label: label, urgency: NoteDue.urgency(note)) }
                if !note.checklist.isEmpty {
                    Text(L10n.f("%lld/%lld done", note.checklistDone, note.checklist.count))
                        .font(DroppyUI.bodyFont(.medium).monospacedDigit())
                        .foregroundStyle(DroppyUI.whiteForeground(0.4))
                }
                Spacer(minLength: 0)
                Text(L10n.s("Saved \u{00B7} Esc to close"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.3))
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
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(item.done ? DroppyUI.success : DroppyUI.whiteForeground(0.4))
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.doneToggle(isDone: item.done, subject: item.text))
            TextField(L10n.s("Item"), text: Binding(
                get: { note.checklist.first { $0.id == item.id }?.text ?? "" },
                set: { text in update { note in if let i = note.checklist.firstIndex(where: { $0.id == item.id }) { note.checklist[i].text = text } } }
            ), prompt: Text(L10n.s("Item")).foregroundStyle(DroppyUI.whitePlaceholder(0.25)))
            .textFieldStyle(.plain)
            .font(DroppyUI.emphasisFont())
            .strikethrough(item.done, color: .white.opacity(0.3))
            .foregroundStyle(DroppyUI.whiteForeground(item.done ? 0.4 : 0.85))
            .focused(focus, equals: .item(item.id))
            .onSubmit { addItem(after: item.id) }
            .onExitCommand(perform: close)
            if hoveredItem == item.id {
                Button {
                    update { $0.checklist.removeAll { $0.id == item.id } }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(DroppyUI.whiteForeground(0.4))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Remove checklist item"))
                .help(L10n.s("Remove item"))
            }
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
                .foregroundStyle(DroppyUI.whiteForeground(0.7))
            Button(action: confirmDelete) {
                Text(L10n.s("Delete"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(DroppyUI.Palette.editorRed, in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DroppyUI.Palette.editorRed.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

    private var missing: Bool { attachment.kind == .file && attachment.resolvedFileURL() == nil }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: missing ? "questionmark.folder" : symbol).font(.system(size: 9, weight: .semibold))
                    Text(missing ? L10n.f("%@ \u{00B7} missing", title) : title)
                        .font(DroppyUI.bodyFont(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(DroppyUI.Palette.attachmentBlue.opacity(missing ? 0.45 : 0.95))
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(help)
            .help(help)
            if let onRemove, hovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(DroppyUI.whiteForeground(0.5))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Remove attachment"))
                .help(L10n.s("Remove from the note"))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 17)
        .frame(maxWidth: 150, alignment: .leading)
        .background(DroppyUI.Palette.attachmentBlue.opacity(0.1), in: Capsule())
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

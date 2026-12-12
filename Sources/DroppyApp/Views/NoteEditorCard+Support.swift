import SwiftUI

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
                .foregroundStyle(DroppyUI.Palette.attachmentBlue.opacity(missing ? 0.45 : 0.95))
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

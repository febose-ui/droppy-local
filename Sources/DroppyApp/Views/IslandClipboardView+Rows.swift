import AppKit
import SwiftUI

extension IslandClipboardView {
    func clipRow(_ item: ClipboardItem) -> some View {
        let status = availability.status(for: item)
        let fingerprint = ClipRowFingerprint(
            item: item,
            status: status,
            copied: copiedID == item.id,
            keyboardSelected: selectedClipID == item.id,
            showTitles: showTitles,
            showTags: showTags,
            showSource: showSourceOverride ?? showSource,
            sourceRevision: sourceIcons.revision,
            canLocate: clipboard.canLocateOriginal(item),
            nearbyAvailable: false,
            savesToNotes: saveToNotes != nil,
            reduceMotion: reduceMotion
        )
        return ClipRowRender(fingerprint: fingerprint) {
            clipRowContent(item, status: status)
        }
    }

    func clipRowContent(_ item: ClipboardItem, status: ClipFileAvailability) -> some View {
        let missing = status == .missing
        let copied = copiedID == item.id
        let title = ClipIntakePresentation.title(for: item)
        let context = ClipIntakePresentation.context(for: item, availability: status)

        let keyboardSelected = selectedClipID == item.id
        return HStack(spacing: 8) {
            Image(systemName: iconName(for: item))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(item.isPinned ? Self.tint : Color.secondary)
                .frame(width: 16, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(item.type == .code ? DroppyUI.mono(9) : DroppyUI.captionFont(.semibold))
                        .foregroundStyle(missing ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if missing {
                        TagPill(text: L10n.s("Missing"), tint: DroppyUI.amber)
                            .help(L10n.s("A file is missing. Check its location in Finder."))
                    }
                }
                if let context {
                    Text(context)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(missing ? DroppyUI.amber : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(context)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { groupDragOverlay(item, availability: status) }

            if missing {
                if clipboard.canLocateOriginal(item) {
                    Button { performLocateOriginal(item) } label: {
                        Label(L10n.s("Locate…"), systemImage: "magnifyingglass")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DroppyUI.amber.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Locate Original…"))
                    .accessibilityLabel(L10n.s("Locate Original…"))
                    .accessibilityHint(L10n.s("Choose the moved original file explicitly."))
                }
            }
            if showTags, let tag = item.tag {
                TagPill(text: tag, tint: Self.tint)
            }
            if (showSourceOverride ?? showSource), let icon = sourceIcon(item) {
                Image(nsImage: icon).resizable().frame(width: 13, height: 13)
                    .accessibilityHidden(true)
            }

            Text(copied ? L10n.s("Copied") : item.timeFormatted)
                .font(DroppyUI.captionFont(copied ? .bold : .medium))
                .foregroundStyle(copied ? Self.tint : Color.secondary)
                .monospacedDigit()

            rowButton(
                item.isPinned ? "pin.fill" : "pin",
                tint: item.isPinned ? Self.tint : Color.secondary,
                help: item.isPinned ? L10n.s("Unpin") : L10n.s("Pin")
            ) {
                clipboard.togglePin(item)
            }

            Menu { clipMenu(item, availability: status) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(L10n.f("More options for %@", title))
            .help(L10n.s("More options for this clip"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .modifier(HoverRowStyle(base: item.isPinned ? 0.07 : 0.035, radius: 9))
        .overlay {
            if keyboardSelected || missing {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(keyboardSelected ? Self.tint.opacity(0.85) : DroppyUI.amber.opacity(0.35),
                                  lineWidth: keyboardSelected ? 1.25 : 0.75)
                    .allowsHitTesting(false)
            }
        }
        .background { shareAnchor(item) }
        .contentShape(Rectangle())
        .onTapGesture { copy(item) }
        .onDrag { dragProvider(for: item) }
        .contextMenu { clipMenu(item, availability: status) }
        .help(item.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ClipIntakePresentation.accessibilityLabel(for: item, availability: status, copied: copied))
        .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
        .accessibilityAddTraits(keyboardSelected ? .isSelected : [])
        .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    func rowButton(_ symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(help)
        .help(help)
    }

    func iconName(for item: ClipboardItem) -> String {
        switch item.type {
        case .images: return "photo"
        case .files: return "doc"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .all: return item.text.hasPrefix("http") ? "link" : "text.alignleft"
        }
    }

    @ViewBuilder func groupDragOverlay(_ item: ClipboardItem, availability status: ClipFileAvailability) -> some View {
        if item.fileURLs.count > 1, status != .missing {
            // Checked live when the drag starts: cached or pending state never
            // authorizes a drag; a member moved or replaced cancels the drag.
            TrayDragSource(url: item.fileURLs[0], additionalURLs: Array(item.fileURLs.dropFirst()), onClick: { copy(item) },
                           urlProvider: { verifiedGroupURLsForDrag(item) }) {}
        }
    }

    func verifiedGroupURLsForDrag(_ item: ClipboardItem) -> [URL] {
        guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return [] }
        guard let urls = live.verifiedFileURLs(using: clipboard.fileProbe) else {
            availability.markMissingIfCurrent(live)
            return []
        }
        return urls
    }

    func dragProvider(for item: ClipboardItem) -> NSItemProvider {
        // Groups use the native multi-item drag surface, never a one-file fallback.
        if item.fileURLs.count > 1 { return NSItemProvider() }
        switch item.type {
        case .files, .images:
            // Asked live when the drag starts, so cached passive availability
            // never authorizes dragging a file replaced since render.
            guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return NSItemProvider() }
            guard let url = live.verifiedFileURLs(using: clipboard.fileProbe)?.first else {
                availability.markMissingIfCurrent(live)
                return NSItemProvider()
            }
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        case .all, .code:
            return NSItemProvider(object: item.text as NSString)
        }
    }

    // MARK: Actions

}

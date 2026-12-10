import SwiftUI
import ImageIO
import UniformTypeIdentifiers

extension IslandClipboardView {
    @ViewBuilder
    func clipMenu(_ item: ClipboardItem, availability status: ClipFileAvailability) -> some View {
        if let link = MeetingLinks.meetingURL(in: item.text), let provider = MeetingLinks.provider(for: link) {
            Button(L10n.f("Join %@ meeting", provider)) { MeetingLinks.join(link) }
            Divider()
        }
        if item.type == .files || item.type == .images, status == .missing, clipboard.canLocateOriginal(item) {
            Button { performLocateOriginal(item) } label: {
                Label(L10n.s("Locate Original…"), systemImage: "magnifyingglass")
            }
            Divider()
        }
        // Passive availability decides whether to show file menu items without
        // blocking render on disk reads; every button still looks the clip up
        // by id and re-verifies every file live on disk when chosen.
        if item.type == .files || item.type == .images, status != .missing {
            let urls = item.fileURLs
            if urls.count > 1 {
                Menu(L10n.s("Quick Look")) {
                    ForEach(urls.indices, id: \.self) { index in
                        Button(urls[index].lastPathComponent) {
                            withVerifiedFiles(item) { if index < $0.count { FilePreviewWindow.shared.show($0[index]) } }
                        }
                    }
                }
            } else {
                Button(L10n.s("Quick Look")) { withVerifiedFiles(item) { FilePreviewWindow.shared.show($0[0]) } }
            }
            Button { share(item) } label: { Label(L10n.s("Share…"), systemImage: "square.and.arrow.up") }
            Button(L10n.s("Share with Droppy…")) { withVerifiedFiles(item) { SharePanelController.shared.show(urls: $0) } }
            if !urls.isEmpty, nearbyCapability.isAvailable {
                Button(L10n.s("Nearby share")) { performNearbyShare(item) }
            }
            Divider()
        }
        if let saveToNotes, item.type != .images {
            Button(L10n.s("Save to Notes")) { saveToNotes(item) }
        }
        Button(item.isPinned ? L10n.s("Unpin") : L10n.s("Pin")) { clipboard.togglePin(item) }
        Button(item.isStarred ? L10n.s("Remove from Favorites") : L10n.s("Add to Favorites")) { clipboard.toggleStar(item) }
        if showTags {
            Menu(L10n.s("Tag")) {
                ForEach(ClipboardService.tags, id: \.self) { tag in
                    Button(tag) { clipboard.setTag(tag, on: item) }
                }
                if item.tag != nil {
                    Divider()
                    Button(L10n.s("Remove Tag")) { clipboard.setTag(nil, on: item) }
                }
            }
        }
        Divider()
        Button(L10n.s("Remove"), role: .destructive) { clipboard.removeItem(item) }
    }

    // MARK: Rows

    func clipRow(_ item: ClipboardItem) -> some View {
        let status = availability.status(for: item)
        let needsNearby = (item.type == .files || item.type == .images) && status != .missing && !item.fileURLs.isEmpty
        let fingerprint = ClipRowFingerprint(
            item: item,
            status: status,
            copied: copiedID == item.id,
            showTags: showTags,
            showSource: showSourceOverride ?? showSource,
            sourceRevision: sourceIcons.revision,
            canLocate: clipboard.canLocateOriginal(item),
            nearbyAvailable: needsNearby ? nearbyCapability.isAvailable : false,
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

        return HStack(spacing: 8) {
            Image(systemName: iconName(for: item))
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(item.isPinned ? Self.tint : Color.secondary)
                .frame(width: 16, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(item.type == .code ? DroppyUI.mono(DroppyUI.TextSize.caption) : DroppyUI.captionFont(.semibold))
                        .foregroundStyle(missing ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if missing { TagPill(text: L10n.s("Missing"), tint: DroppyUI.amber) }
                }
                if let context {
                    Text(context)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(missing ? DroppyUI.amber : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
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
                            .padding(.horizontal, DroppyUI.Space.s)
                            .padding(.vertical, DroppyUI.Space.xxs)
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
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(L10n.f("More options for %@", title))
            .help(L10n.s("More options for this clip"))
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.xs)
        .modifier(HoverRowStyle(base: item.isPinned ? 0.07 : 0.035))
        .background { shareAnchor(item) }
        .contentShape(Rectangle())
        .onTapGesture { copy(item) }
        .onDrag { dragProvider(for: item) }
        .contextMenu { clipMenu(item, availability: status) }
        .help(item.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ClipIntakePresentation.accessibilityLabel(for: item, availability: status, copied: copied))
        .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
        .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    func rowButton(_ symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.captionFont(.semibold))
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

}

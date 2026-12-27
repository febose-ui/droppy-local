import AppKit
import SwiftUI

extension IslandClipboardView {
    func clipCard(_ item: ClipboardItem) -> some View {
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
            clipCardContent(item, status: status)
        }
    }

    func clipCardContent(_ item: ClipboardItem, status: ClipFileAvailability) -> some View {
        let missing = status == .missing
        let copied = copiedID == item.id
        let kind = ClipKind.of(item)
        let swatch = kind.swatch
        // Chips sit on a picture or a colour as white pills, as Droppy's do.
        // An image clip waits for its passive availability check before loading
        // art so unverified or slow files aren't read synchronously in body.
        let onArt = (kind == .image && status == .available) || swatch != nil
        let keyboardSelected = selectedClipID == item.id
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        // The artwork is decoded off the main thread at the size the card
        // draws it; a full-resolution screenshot decode used to run here in
        // the body (see ClipArtwork).
        let artPath = kind == .image && status == .available ? item.text : ""
        return ClipCardArt(path: artPath) { art in
            ZStack {
                cardPreview(item, kind: kind, missing: missing, image: art.image)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale))
            .background {
                if let swatch {
                    shape.fill(Color(nsColor: swatch))
                        .overlay {
                            shape.fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.16), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .center
                                )
                            )
                        }
                } else {
                    let useGlass = !reduceTransparency && !snapshotReduceTransparency
                    ZStack {
                        if useGlass {
                            shape.fill(DroppyUI.Palette.deepCardSurface.opacity(0.28))
                            shape.fill(Color.white.opacity(kind == .code ? 0.04 : 0.06))
                        } else {
                            shape.fill(DroppyUI.Palette.deepCardSurface)
                        }
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(useGlass ? (kind == .code ? 0.09 : 0.13) : 0.045), location: 0),
                                    .init(color: Color.white.opacity(useGlass ? 0.03 : 0.01), location: 0.34),
                                    .init(color: Color.clear, location: 0.68),
                                    .init(color: Color.white.opacity(useGlass ? 0.04 : 0), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .overlay(alignment: .bottom) {
                cardFooter(item, kind: kind, missing: missing, copied: copied, pixelSize: art.pixelSize, swatch: swatch)
            }
            .overlay { groupDragOverlay(item, availability: status) }
            .overlay(alignment: .top) { cardHeader(item, kind: kind, onArt: onArt, availability: status) }
            .overlay {
                if copied || keyboardSelected {
                    shape.strokeBorder(
                        copied ? Self.tint.opacity(0.92) : Self.tint.opacity(0.78),
                        lineWidth: 1.5
                    )
                } else {
                    shape.strokeBorder(
                        LiquidGlassRim.card(
                            tint: item.isPinned ? Self.tint : nil,
                            highlighted: item.isPinned
                        ),
                        lineWidth: 0.75
                    )
                }
            }
            .clipShape(shape)
            .modifier(HoverSheen(radius: 12, amount: 0.04))
            .background { shareAnchor(item) }
            .contentShape(shape)
            .onTapGesture { copy(item) }
            .onDrag { dragProvider(for: item) }
            .contextMenu { clipMenu(item, availability: status) }
            .help(item.text)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(cardAccessibilityLabel(item, kind: kind, status: status, copied: copied))
            .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
            .accessibilityAddTraits(keyboardSelected ? .isSelected : [])
            .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    func cardHeader(_ item: ClipboardItem, kind: ClipKind, onArt: Bool, availability status: ClipFileAvailability) -> some View {
        let ink: Color = onArt ? .black : Color.primary
        let fill: Color = onArt ? .white.opacity(0.92) : .clear
        return HStack(spacing: 2) {
            if showTitles || (showTags && item.tag != nil) {
                HStack(spacing: 2) {
                    if (showSourceOverride ?? showSource), let icon = sourceIcon(item) {
                        Image(nsImage: icon).resizable().frame(width: 11, height: 11)
                            .accessibilityHidden(true)
                    }
                    Text(showTags ? (item.tag ?? kind.label) : kind.label)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(ink.opacity(onArt ? 1 : 0.85))
                        .layoutPriority(1)
                    Text(L10n.f("\u{00B7} %@", ClipKind.ago(item.date)))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(ink.opacity(onArt ? 0.58 : 0.45))
                        .minimumScaleFactor(0.85)
                }
                .lineLimit(1)
                .padding(.horizontal, onArt ? 4 : 1)
                .frame(height: 17)
                .background(fill, in: Capsule())
            }
            Spacer(minLength: 0)
            if item.isStarred {
                Image(systemName: "star.fill").font(.system(size: 7.5)).foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
            }
            if item.isPinned {
                Image(systemName: "pin.fill").font(.system(size: 7.5)).foregroundStyle(onArt ? .black.opacity(0.7) : Color.primary.opacity(0.75))
                    .accessibilityHidden(true)
            }
            Menu { clipMenu(item, availability: status) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ink.opacity(onArt ? 0.8 : 0.55))
                    .frame(width: 18, height: 17)
                    .background(fill, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.f("More options for %@", ClipIntakePresentation.title(for: item)))
            .help(L10n.s("More options for this clip"))
        }
        .padding(.horizontal, 6)
        .padding(.top, 5)
    }

    /// A file card is announced by its file name and state, not just its kind;
    /// other cards keep the kind, age and pin/star facts.
    func cardAccessibilityLabel(_ item: ClipboardItem, kind: ClipKind,
                                        status: ClipFileAvailability, copied: Bool) -> String {
        if item.type == .files || item.type == .images {
            return ClipIntakePresentation.accessibilityLabel(for: item, availability: status, copied: copied)
        }
        var label = IslandAccessibility.clip(kind: kind.label, ago: ClipKind.ago(item.date),
                                             pinned: item.isPinned, starred: item.isStarred)
        if copied { label += ", " + L10n.s("Copied") }
        return label
    }

    @ViewBuilder
    func cardPreview(_ item: ClipboardItem, kind: ClipKind, missing: Bool, image: NSImage?) -> some View {
        if missing {
            VStack(alignment: .leading, spacing: 3) {
                Text(ClipIntakePresentation.title(for: item))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let context = ClipIntakePresentation.context(for: item, availability: .missing) {
                    Text(context)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.amber)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 28)
        } else {
            switch kind {
            case .image:
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 6)
                }
            case .file:
                // Type-based icon from the filename extension only; never calls
                // NSWorkspace.icon(forFile:) on the path during render so slow
                // volumes, pending files, and replaced files aren't read on disk.
                Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                    .resizable()
                    .frame(width: 34, height: 34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .link:
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Self.tint)
                    .frame(width: 30, height: 30)
                    .background(Self.tint.opacity(0.16), in: Circle())
                    .overlay { Circle().strokeBorder(Self.tint.opacity(0.28), lineWidth: 0.75) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .color(let hex):
                Text(hex)
                    .font(DroppyUI.font(DroppyUI.TextSize.emphasis, .bold, rounded: true))
                    .foregroundStyle(kind.swatchInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .text, .code:
                Text(item.previewText)
                    .font(kind == .code ? DroppyUI.mono(9) : DroppyUI.captionFont(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.top, 28)
                    .padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder
    func cardFooter(_ item: ClipboardItem, kind: ClipKind, missing: Bool, copied: Bool, pixelSize: (width: Int, height: Int)?, swatch: NSColor?) -> some View {
        let ink: Color = swatch != nil ? kind.swatchInk.opacity(0.7) : Color.primary.opacity(0.55)
        Group {
            if copied {
                footerPill(L10n.s("Copied"), strong: true)
            } else if missing {
                if clipboard.canLocateOriginal(item) {
                    Button { performLocateOriginal(item) } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 7.5, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(L10n.s("Locate Original…"))
                        }
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.horizontal, 6)
                        .frame(height: 15)
                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Locate Original…"))
                } else {
                    Text(L10n.s("Missing"))
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.horizontal, 6)
                        .frame(height: 15)
                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                        .help(L10n.s("A file is missing. Check its location in Finder."))
                }
            } else if kind == .image {
                if let size = pixelSize {
                    footerPill(L10n.f("%lld \u{00D7} %lld", size.width, size.height), strong: false)
                } else {
                    HStack(spacing: 6) {
                        Text(ClipIntakePresentation.title(for: item))
                            .truncationMode(.middle)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 4)
                        if let context = ClipIntakePresentation.shortContext(for: item) {
                            Text(context)
                                .truncationMode(.middle)
                                .foregroundStyle(Color.secondary)
                                .layoutPriority(-1)
                        }
                    }
                    .foregroundStyle(ink)
                }
            } else if kind == .file {
                HStack(spacing: 6) {
                    Text(ClipIntakePresentation.title(for: item))
                        .truncationMode(.middle)
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 4)
                    if let context = ClipIntakePresentation.shortContext(for: item) {
                        Text(context)
                            .truncationMode(.middle)
                            .foregroundStyle(Color.secondary)
                            .layoutPriority(-1)
                    }
                }
                .foregroundStyle(ink)
            } else {
                Text(kind.footnote(for: item.text))
                    .truncationMode(.middle)
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: kind == .link ? .leading : .center)
            }
        }
        .font(DroppyUI.captionFont(.medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    func footerPill(_ text: String, strong: Bool) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(strong ? .white : Color.primary)
            .padding(.horizontal, 6)
            .frame(height: 15)
            .background(strong ? AnyShapeStyle(Self.tint) : AnyShapeStyle(Color.primary.opacity(0.12)), in: Capsule())
    }

    func sourceIcon(_ item: ClipboardItem) -> NSImage? {
        sourceIcons.icon(forBundleID: item.sourceBundleID)
    }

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

}

import SwiftUI
import ImageIO
import UniformTypeIdentifiers

extension IslandClipboardView {
    // MARK: Cards

    /// The "New clipboard" layout, after Droppy's cards: what it is and how long
    /// ago along the top, the clip itself in the middle, one fact at the foot.
    func clipCard(_ item: ClipboardItem) -> some View {
        let status = availability.status(for: item)
        let needsNearby = (item.type == .files || item.type == .images) && status != .missing && !item.fileURLs.isEmpty
        let fingerprint = ClipRowFingerprint(
            item: item,
            status: status,
            copied: copiedID == item.id,
            showTitles: showTitles,
            showTags: showTags,
            showSource: showSourceOverride ?? showSource,
            sourceRevision: sourceIcons.revision,
            canLocate: clipboard.canLocateOriginal(item),
            nearbyAvailable: needsNearby ? nearbyCapability.isAvailable : false,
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
            .frame(height: 108)
            .background(swatch.map { Color(nsColor: $0) } ?? Color.primary.opacity(0.07), in: shape)
            .overlay(alignment: .bottom) {
                cardFooter(item, kind: kind, missing: missing, copied: copied, pixelSize: art.pixelSize, swatch: swatch)
            }
            .overlay { groupDragOverlay(item, availability: status) }
            .overlay(alignment: .top) { cardHeader(item, kind: kind, onArt: onArt, availability: status) }
            .overlay {
                shape.strokeBorder(copied ? Color.primary.opacity(0.9) : Color.primary.opacity(item.isPinned ? 0.34 : 0.1), lineWidth: copied ? 2 : 1)
            }
            .clipShape(shape)
            .background { shareAnchor(item) }
            .contentShape(shape)
            .onTapGesture { copy(item) }
            .onDrag { dragProvider(for: item) }
            .contextMenu { clipMenu(item, availability: status) }
            .help(item.text)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(IslandAccessibility.clip(kind: kind.label, ago: ClipKind.ago(item.date),
                                                        pinned: item.isPinned, starred: item.isStarred))
            .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
            .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    func cardHeader(_ item: ClipboardItem, kind: ClipKind, onArt: Bool, availability status: ClipFileAvailability) -> some View {
        let ink: Color = onArt ? .black : Color.primary
        let fill: Color = onArt ? .white.opacity(0.92) : Color.primary.opacity(0.1)
        return HStack(spacing: 3) {
            if showTitles || (showTags && item.tag != nil) {
                HStack(spacing: 3) {
                    if (showSourceOverride ?? showSource), let icon = sourceIcon(item) {
                        Image(nsImage: icon).resizable().frame(width: 11, height: 11)
                    }
                    Text(showTags ? (item.tag ?? kind.label) : kind.label)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(ink)
                    Text(L10n.f("\u{00B7} %@", ClipKind.ago(item.date)))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(ink.opacity(0.55))
                }
                .lineLimit(1)
                .padding(.horizontal, DroppyUI.Space.xs)
                .frame(height: 17)
                .background(fill, in: Capsule())
            }
            Spacer(minLength: 0)
            if item.isStarred {
                Image(systemName: "star.fill").font(DroppyUI.captionFont()).foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
            }
            if item.isPinned {
                Image(systemName: "pin.fill").font(DroppyUI.captionFont()).foregroundStyle(onArt ? .black.opacity(0.7) : Color.primary)
                    .accessibilityHidden(true)
            }
            Menu { clipMenu(item, availability: status) } label: {
                Image(systemName: "ellipsis")
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(ink.opacity(0.8))
                    .frame(width: 20, height: 17)
                    .background(fill, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.s("More options for this clip"))
        }
        .padding(DroppyUI.Space.xs)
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
            .padding(.horizontal, DroppyUI.Space.sm)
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
                        .font(DroppyUI.font(20, .medium))
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, DroppyUI.Space.s)
                }
            case .file:
                // Type-based icon from the filename extension only; never calls
                // NSWorkspace.icon(forFile:) on the path during render so slow
                // volumes, pending files, and replaced files aren't read on disk.
                Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                    .resizable()
                    .frame(width: 34, height: 34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, DroppyUI.Space.s)
            case .link:
                Image(systemName: "link")
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 30, height: 30)
                    .background(DroppyUI.Palette.actionBlue, in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, DroppyUI.Space.s)
            case .color(let hex):
                Text(hex)
                    .font(DroppyUI.emphasisFont(.bold))
                    .foregroundStyle(kind.swatchInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, DroppyUI.Space.s)
            case .text, .code:
                Text(item.previewText)
                    .font(kind == .code ? DroppyUI.mono(DroppyUI.TextSize.caption) : DroppyUI.captionFont(.medium))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .padding(.top, 28)
                    .padding(.bottom, DroppyUI.Space.xl)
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
                                .font(DroppyUI.captionFont(.semibold))
                            Text(L10n.s("Locate Original…"))
                        }
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.horizontal, DroppyUI.Space.s)
                        .frame(height: 15)
                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Locate Original…"))
                } else {
                    Text(L10n.s("Missing")).foregroundStyle(DroppyUI.amber)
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
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.bottom, DroppyUI.Space.s)
    }

    func footerPill(_ text: String, strong: Bool) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(strong ? .white : Color.primary)
            .padding(.horizontal, DroppyUI.Space.s)
            .frame(height: 15)
            .background(strong ? AnyShapeStyle(Self.tint) : AnyShapeStyle(Color.primary.opacity(0.12)), in: Capsule())
    }

    func sourceIcon(_ item: ClipboardItem) -> NSImage? {
        sourceIcons.icon(forBundleID: item.sourceBundleID)
    }

}

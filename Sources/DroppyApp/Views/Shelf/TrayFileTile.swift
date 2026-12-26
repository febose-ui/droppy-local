import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

struct TrayFileTile: View {
    let item: ShelfTrayStore.Item
    @ObservedObject var tray: ShelfTrayStore
    var isSelected = false
    var onSelect: (() -> Void)? = nil
    @State private var hovering = false
    /// Actionable feedback from the last Locate File attempt or a blocked
    /// Share/Quick Look; the entry stays Missing underneath so Locate File
    /// retries or Remove goes.
    @State private var notice: TrayTileNotice?
    /// The action a moved file blocked, resumed once if the notice's
    /// Locate File button finds the file. Cleared with the notice.
    @State private var blockedAction: TrayFileAction?
    /// The tile's drag surface, captured once so the share picker can
    /// anchor to it.
    @State private var sourceBox = TrayDragSource.SourceViewBox()
    var reviewInRecipes: (() -> Void)? = nil

    /// `notice` seeds the message line, for offscreen renders only.
    init(item: ShelfTrayStore.Item, tray: ShelfTrayStore, notice: TrayTileNotice? = nil,
         isSelected: Bool = false, onSelect: (() -> Void)? = nil, reviewInRecipes: (() -> Void)? = nil) {
        self.item = item
        self.tray = tray
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.reviewInRecipes = reviewInRecipes
        _notice = State(initialValue: notice)
    }

    private var stale: Bool { tray.staleEvidence.contains(item.id) }
    private var canRelink: Bool { tray.canRelink(item) }

    var body: some View {
        let missing = item.isMissing()
        let unavailable = missing || stale
        VStack(spacing: 4) {
            Image(nsImage: ClipFileIcon.icon(forPath: item.path))
                .resizable()
                .frame(width: 44, height: 44)
                .opacity(unavailable ? 0.45 : 1)
                .overlay(alignment: .topLeading) {
                    if item.copyFailed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.orange)
                            .accessibilityLabel(L10n.f("Couldn\u{2019}t make a private copy of %@", item.name))
                    }
                }
            Text(item.name)
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(unavailable ? 0.45 : 0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 66)
            if let notice {
                // One short line; the whole sentence is in the tooltip and
                // what VoiceOver reads. A Locate File headline is drawn as
                // a button above the drag surface instead (see below), so
                // this copy only holds its place.
                noticeLine(notice)
                    .accessibilityLabel(notice.detail)
                    .opacity(notice.offersLocate ? 0 : 1)
                    .accessibilityHidden(notice.offersLocate)
            } else if item.preparedCopy != nil {
                Text(L10n.s("Copy"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.accent)
                    .padding(.horizontal, DroppyUI.Space.xs)
                    .padding(.vertical, 1)
                    .background(DroppyUI.accent.opacity(0.12), in: Capsule())
                    .help(L10n.s("Drag hands the prepared copy: the exact verified bytes, unaffected by later edits."))
            } else if stale {
                Text(L10n.s("Changed"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.horizontal, DroppyUI.Space.xs)
                    .padding(.vertical, 1)
                    .background(DroppyUI.amber.opacity(0.12), in: Capsule())
                    .help(L10n.s("This file changed after it was reviewed. Review it again or remove it."))
            } else if missing {
                Text(L10n.s("Missing"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.horizontal, DroppyUI.Space.xs)
                    .padding(.vertical, 1)
                    .background(DroppyUI.amber.opacity(0.12), in: Capsule())
            }
        }
        .frame(width: 72, height: 78)
        .background(isSelected ? DroppyUI.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? DroppyUI.accent : .clear, lineWidth: 1.5)
        }
        .overlay {
            TrayDragSource(url: item.url, onClick: onSelect, onDragEnded: { operation in
                tray.clearAfterDelivery(operation)
            }, fileAvailable: !unavailable,
            // Re-resolve through the store at gesture time: the row may have
            // been relinked (fresh path) or its file replaced on disk since
            // this tile last rendered.
            urlProvider: {
                // A committed prepared copy is handed off as-is: the exact
                // verified bytes, independent of any later source edit, and
                // the provider performs zero inspection of the source. Rows
                // without one resolve the live reference exactly as before.
                if let prepared = tray.preparedCopyURL(for: item) { return [prepared] }
                return TrayShare.verifiedURL(for: item, in: tray).map { [$0] } ?? []
            },
            onSourceView: { sourceBox.view = $0 }, itemID: item.id,
            noticeHelp: notice?.detail) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) { tray.removeAfterDrag(item) }
            }
        }
        .overlay {
            if let notice, notice.offersLocate {
                // Same layout as the tile, so the button lands exactly on
                // the message line; the clear parts take no clicks and the
                // drag surface keeps working around it.
                VStack(spacing: 4) {
                    Color.clear.frame(width: 44, height: 44)
                    Text(item.name).font(DroppyUI.captionFont(.medium)).lineLimit(1).hidden()
                    Button { locateFile(resuming: blockedAction) } label: { noticeLine(notice) }
                        .buttonStyle(DroppyPressStyle())
                        .help(notice.detail)
                        .accessibilityLabel(L10n.s("Locate File…"))
                        .accessibilityHint(L10n.s("Find the moved file, then continue."))
                }
                .frame(width: 72, height: 78)
            }
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(DroppyUI.titleFont())
                    .foregroundStyle(.white, DroppyUI.accent)
                    .padding(3)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering || item.pinned {
                HStack(spacing: 4) {
                    if canRelink {
                        Button { locateFile() } label: {
                            Image(systemName: "magnifyingglass")
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help(L10n.s("Locate File…"))
                        .accessibilityLabel(L10n.s("Locate File…"))
                    }
                    Button { tray.togglePin(id: item.id) } label: {
                        Image(systemName: item.pinned ? "pin.fill" : "pin")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(item.pinned ? DroppyUI.amber : DroppyUI.whiteForeground(0.8))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(item.pinned ? L10n.s("Unpin · keep through retention") : L10n.s("Pin · keep through retention"))
                    .accessibilityLabel(item.pinned ? L10n.f("Unpin %@", item.name) : L10n.f("Pin %@", item.name))
                    if hovering {
                        Button { tray.remove(item) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(DroppyUI.emphasisFont())
                                .foregroundStyle(DroppyUI.whiteForeground(0.8))
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help(L10n.s("Remove from Basket"))
                        .accessibilityLabel(L10n.s("Remove from Basket"))
                    }
                }
            }
        }
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
            if canRelink {
                Button(L10n.s("Locate File\u{2026}")) { locateFile() }
            }
            Button(item.pinned ? L10n.f("Unpin %@", item.name) : L10n.f("Pin %@", item.name)) {
                tray.togglePin(id: item.id)
            }
            if !missing {
                Button(L10n.s("Quick Look")) { perform(.quickLook) }
            }
            Button(L10n.s("Remove from Basket")) { tray.remove(item) }
        }
        .contextMenu {
            // Re-check at menu time: `missing`/`canRelink` were computed when
            // the tile last rendered and can be stale if Finder changed the
            // file since.
            let gone = item.isMissing()
            if tray.staleEvidence.contains(item.id) {
                Button(L10n.s("Review current contents")) {
                    Task { _ = await tray.reReviewParked(id: item.id) }
                }
                Button(L10n.s("Remove from Basket")) { tray.remove(item) }
                Divider()
            }
            if item.outputSignet != nil, item.isDirectReference {
                if item.preparedCopy != nil {
                    Button(L10n.s("Use live file for drag")) { tray.clearPreparedDragCopy(id: item.id) }
                    Divider()
                } else {
                    Button(L10n.s("Prepare copy to drag")) {
                        Task { _ = await tray.prepareDragCopy(id: item.id) }
                    }
                    Divider()
                }
            }
            if tray.canRelink(item) {
                Button(L10n.s("Locate File…")) { locateFile() }
                Divider()
            }
            Button(item.pinned ? L10n.s("Unpin") : L10n.s("Pin")) { tray.togglePin(id: item.id) }
            if let folderID = item.folderID,
               let folder = tray.folders.first(where: { $0.id == folderID }),
               tray.pinnedFolders.contains(folder.path) {
                Button(L10n.s("Stop keeping folder")) { tray.togglePinnedFolder(folder.path) }
            } else if let folderID = item.folderID,
                      let folder = tray.folders.first(where: { $0.id == folderID }) {
                Button(L10n.s("Keep folder")) { tray.togglePinnedFolder(folder.path) }
            }
            if let reviewInRecipes {
                Button(L10n.s("Review in Drop Recipes")) { reviewInRecipes() }
                Divider()
            }
            Button(L10n.s("Quick Look")) { perform(.quickLook) }
                .disabled(gone)
            Button {
                perform(.share)
            } label: {
                Label(L10n.s("Share…"), systemImage: "square.and.arrow.up")
            }
                .disabled(gone)
            Button(L10n.s("Share with Droppy…")) { perform(.shareWithDroppy) }
                .disabled(gone)
            Divider()
            Button(L10n.s("Remove from Basket"), role: .destructive) { tray.remove(item) }
        }
        .help(Text(notice?.detail ?? (missing
              ? L10n.s("This file is missing. Choose Locate File… from the menu.")
              : item.copyFailed
                ? L10n.f("Couldn’t make a private copy of %@", item.name)
                : item.path)))
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            // Never pull a notice (or its button) out from under the pointer.
            while hovering, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            notice = nil
            blockedAction = nil
        }
    }

    private func noticeLine(_ notice: TrayTileNotice) -> some View {
        HStack(spacing: 2) {
            if notice.offersLocate {
                Image(systemName: "magnifyingglass")
                    .font(DroppyUI.font(TrayTileNotice.fontSize, .bold))
                    .accessibilityHidden(true)
            }
            Text(notice.short)
        }
            .font(DroppyUI.font(TrayTileNotice.fontSize, .semibold))
            .foregroundStyle(DroppyUI.Palette.missingFileRed)
            .lineLimit(1)
            .minimumScaleFactor(TrayTileNotice.minimumScale)
            .padding(.horizontal, notice.offersLocate ? TrayTileNotice.buttonPadding : 0)
            .padding(.vertical, notice.offersLocate ? 1 : 0)
            .background(DroppyUI.Palette.missingFileRed.opacity(notice.offersLocate ? 0.14 : 0), in: Capsule())
            .frame(width: TrayTileNotice.width)
    }

    /// Every file action goes through the live, identity-checked row. A
    /// moved file that Locate File can find remembers the action so the
    /// notice's button can continue it.
    private func perform(_ action: TrayFileAction) {
        // Explicit actions can await, so rows carrying reviewed evidence are
        // preflighted first: a mutation after the window appeared is caught
        // now instead of silently using the altered content. Legacy rows take
        // the same synchronous resolve they always did.
        guard item.outputSignet != nil else { performResolved(action) ; return }
        Task { @MainActor in
            switch await TrayShare.preflight(item, in: tray) {
            case .success: performResolved(action)
            case .failure(let reason): updateNotice(TrayShare.feedback(for: reason), blocking: action)
            }
        }
    }

    private func performResolved(_ action: TrayFileAction) {
        switch action {
        case .share:
            updateNotice(TrayShare.share(item: item, in: tray, anchor: sourceBox.view).feedback, blocking: action)
        case .quickLook:
            guard let url = verifiedOrExplain(blocking: action) else { return }
            FilePreviewWindow.shared.show(url)
        case .shareWithDroppy:
            guard let url = verifiedOrExplain(blocking: action) else { return }
            SharePanelController.shared.show(urls: [url])
        }
    }

    /// The live verified URL for Quick Look / Share with Droppy, or nil
    /// after explaining on the tile why nothing opened.
    private func verifiedOrExplain(blocking action: TrayFileAction) -> URL? {
        switch TrayShare.resolve(item, in: tray) {
        case .success(let url): return url
        case .failure(let reason): updateNotice(TrayShare.feedback(for: reason), blocking: action); return nil
        }
    }

    /// Show and announce feedback only on the current visible tile.
    private func updateNotice(_ feedback: TrayTileNotice?, blocking action: TrayFileAction? = nil) {
        guard let view = sourceBox.view, TrayShare.canShowFeedback(on: view, for: item, in: tray) else { return }
        blockedAction = feedback?.offersLocate == true ? action : nil
        notice = feedback
        guard let feedback else { return }
        NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [
            .announcement: feedback.detail,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// One Locate File attempt through the injectable flow: cancel is
    /// silent, a refused pick explains itself on the tile and keeps the
    /// entry Missing, and a good pick clears the error and restores the
    /// tile's normal actions. Started from a blocked action's notice, a
    /// good pick then continues that action once.
    private func locateFile(resuming action: TrayFileAction? = nil) {
        blockedAction = nil
        var resume: TrayFileAction?
        switch TrayRelinkFlow.locate(item: item, in: tray, pick: { TrayRelinkFlow.pickFile(for: $0) },
                                     thenResume: action, perform: { resume = $0 }) {
        case .silent: break
        case .cleared: notice = nil
        case .message(let feedback): updateNotice(feedback)
        }
        // After the notice is cleared, so a fresh block can still explain itself.
        if let resume { perform(resume) }
    }
}

/// An AppKit drag rather than `.onDrag`, which can't say whether the file
/// actually landed somewhere. Auto-remove needs to know.

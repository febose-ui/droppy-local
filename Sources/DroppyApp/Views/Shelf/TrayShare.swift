import AppKit

/// The tray tile's system-share entry point. `ShareLink` captured
/// `item.url` when the menu was built, so a file moved or replaced
/// afterwards would share the stale path; this resolves the live row and
/// verifies its identity at tap time, then presents the standard macOS
/// sharing picker anchored to the tile.
@MainActor
enum TrayShare {
    /// Why an action-time file action did not dispatch.
    enum Blocked: Error, Equatable {
        /// The row is still in the tray but its file is gone or was
        /// replaced. `canRelink` is true for a pinned direct reference,
        /// whose recovery is Locate File (the pin is left as it was).
        case missing(canRelink: Bool)
        /// The row is no longer in the tray.
        case removed
        /// The anchor view is gone, off screen, or belongs to another row,
        /// so nothing is presented from it.
        case anchorUnavailable
        /// The row parked through the reviewed flow and its content no
        /// longer matches the reviewed evidence. Using it would silently
        /// pass off altered content as what the user reviewed.
        case stale
    }

    enum Outcome: Equatable {
        case presented
        case blocked(Blocked)

        /// Brief tile feedback for a blocked action; reuses the tile's
        /// existing message line (and its help/accessibility text).
        var feedback: TrayTileNotice? {
            guard case .blocked(let reason) = self else { return nil }
            return TrayShare.feedback(for: reason)
        }
    }

    /// Follow an identity-verified move if possible, then resolve the live row.
    static func resolve(_ item: ShelfTrayStore.Item, in tray: ShelfTrayStore) -> Result<URL, Blocked> {
        tray.recoverMovedFile(id: item.id)
        return resolveCurrent(id: item.id, in: tray)
    }

    private static func resolveCurrent(id: UUID, in tray: ShelfTrayStore) -> Result<URL, Blocked> {
        guard let live = tray.items.first(where: { $0.id == id }) else { return .failure(.removed) }
        guard !live.isMissing() else { return .failure(.missing(canRelink: tray.canRelink(live))) }
        // The stale set is refreshed off-main on explicit use only; consulting
        // it here adds no reads to the drag/share path. Legacy rows carry no
        // evidence and are never in it, so their behavior is unchanged.
        guard !tray.staleEvidence.contains(id) else { return .failure(.stale) }
        return .success(live.url)
    }

    /// Action-time verification for explicit operations that can await
    /// (Quick Look, Share, batch actions). Rows carrying reviewed evidence get
    /// one bounded off-main capture (≤128 KiB) compared against the LIVE row's
    /// evidence, so a mutation after the window's appear-refresh is still
    /// caught; the stale set is updated as a side effect, which is what also
    /// stops the synchronous drag provider. Race-proofed by re-resolving the
    /// live row after the capture: a removed row is `.removed`, a re-reviewed
    /// row is compared against its new evidence, and a capture torn by a
    /// concurrent edit simply fails closed as stale. Legacy rows never get
    /// reads here — they resolve exactly as before, evidence-free.
    @MainActor
    static func preflight(_ item: ShelfTrayStore.Item, in tray: ShelfTrayStore) async -> Result<URL, Blocked> {
        guard item.outputSignet != nil else { return resolve(item, in: tray) }
        let path = item.path
        let captured = await StructuredOffMain.immediate(priority: .userInitiated) {
            DropRecipeOutputSignet.capture(for: URL(fileURLWithPath: path))
        }
        tray.recoverMovedFile(id: item.id)
        guard let live = tray.items.first(where: { $0.id == item.id }) else { return .failure(.removed) }
        guard !live.isMissing() else { return .failure(.missing(canRelink: tray.canRelink(live))) }
        // A capture failure means the file could not even be read — unusable
        // either way, so it follows the missing path rather than pretending.
        guard let captured, let evidence = live.outputSignet else {
            return .failure(.missing(canRelink: tray.canRelink(live)))
        }
        if captured == evidence {
            tray.markParkedEvidence(id: live.id, stale: false)
            return .success(live.url)
        }
        tray.markParkedEvidence(id: live.id, stale: true)
        return .failure(.stale)
    }

    /// The URL a share/preview action may use right now. Nil means nothing
    /// may be dispatched.
    static func verifiedURL(for item: ShelfTrayStore.Item, in tray: ShelfTrayStore) -> URL? {
        try? resolve(item, in: tray).get()
    }

    nonisolated static func feedback(for reason: Blocked) -> TrayTileNotice {
        switch reason {
        case .missing(canRelink: true):
            return TrayTileNotice(short: L10n.s("Locate"),
                                  detail: L10n.s("This file is missing. Choose Locate File… from the menu."),
                                  offersLocate: true)
        case .missing(canRelink: false):
            return TrayTileNotice(short: L10n.s("Unavailable"),
                                  detail: L10n.s("This file is no longer available."))
        case .removed:
            return TrayTileNotice(short: L10n.s("Removed"),
                                  detail: L10n.s("This file was removed from the Basket."))
        case .anchorUnavailable:
            return TrayTileNotice(short: L10n.s("Try again"),
                                  detail: L10n.s("Couldn't open Share here. Try again."))
        case .stale:
            return TrayTileNotice(short: L10n.s("Changed"),
                                  detail: L10n.s("This file changed after it was reviewed. Review it again or remove it."))
        }
    }

    private static func anchorWindow(for view: NSView?, itemID: UUID) -> NSWindow? {
        guard let source = view as? TrayDragSource.SourceView, source.representedItemID == itemID,
              let window = source.window, window.isVisible,
              !source.isHiddenOrHasHiddenAncestor, !source.visibleRect.isEmpty else { return nil }
        var ancestor = source.superview
        // The scroll view can keep a tile mounted outside its viewport.
        while let view = ancestor {
            if let clip = view as? NSClipView, let document = clip.documentView,
               !clip.documentVisibleRect.intersects(source.convert(source.bounds, to: document)) {
                return nil
            }
            ancestor = view.superview
        }
        return window
    }

    /// A notice belongs only on this row's current visible tile.
    static func canShowFeedback(on view: NSView?, for item: ShelfTrayStore.Item, in tray: ShelfTrayStore) -> Bool {
        anchorWindow(for: view, itemID: item.id) != nil && tray.items.contains { $0.id == item.id }
    }

    /// Present the share UI for the currently verified file only, exactly
    /// once. The anchor is checked first; the identity check is the last
    /// step before presenting, so a moved or reused path never reaches the
    /// OS. `present` is injectable so tests capture the URL without showing
    /// a real picker; production shows `NSSharingServicePicker` — the same
    /// system share sheet `ShareLink` used — anchored below the tile. Once
    /// the OS accepts a valid URL, what a recipient does with it is outside
    /// the app's control.
    @discardableResult
    static func share(item: ShelfTrayStore.Item, in tray: ShelfTrayStore, anchor: NSView?,
                      present: @MainActor (URL, NSView) -> Void = showPicker) -> Outcome {
        guard let anchor, let window = anchorWindow(for: anchor, itemID: item.id) else {
            return .blocked(.anchorUnavailable)
        }
        // Following a move publishes a row update and can unmount the tile.
        // Recheck the same anchor before the final, read-only identity check.
        tray.recoverMovedFile(id: item.id)
        guard anchorWindow(for: anchor, itemID: item.id) === window else {
            return .blocked(.anchorUnavailable)
        }
        switch resolveCurrent(id: item.id, in: tray) {
        case .failure(let reason): return .blocked(reason)
        case .success(let url):
            present(url, anchor)
            return .presented
        }
    }

    static func showPicker(_ url: URL, _ view: NSView) {
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }
}

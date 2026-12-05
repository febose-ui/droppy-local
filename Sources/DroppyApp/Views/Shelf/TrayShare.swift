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

    /// Resolve the live row at action time: the current path (a relink's
    /// new one, never the rendered snapshot) when the file is present and
    /// identity-verified, otherwise why not.
    static func resolve(_ item: ShelfTrayStore.Item, in tray: ShelfTrayStore) -> Result<URL, Blocked> {
        guard var live = tray.items.first(where: { $0.id == item.id }) else { return .failure(.removed) }
        // A Finder rename or move is followed here, identity-verified, so
        // the action goes ahead without asking for Locate File.
        if live.isMissing(), tray.recoverMovedFile(id: item.id),
           let recovered = tray.items.first(where: { $0.id == item.id }) {
            live = recovered
        }
        guard !live.isMissing() else { return .failure(.missing(canRelink: tray.canRelink(live))) }
        return .success(live.url)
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
        }
    }

    /// A view a picker may anchor to: in a window that is on screen, not
    /// hidden, and — for a tray drag surface — the one armed for this row.
    static func isUsableAnchor(_ view: NSView?, for item: ShelfTrayStore.Item) -> Bool {
        guard let view, canShowFeedback(on: view) else { return false }
        if let source = view as? TrayDragSource.SourceView, source.representedItemID != item.id { return false }
        return true
    }

    /// Whether `view` is currently visible, so feedback placed there can
    /// actually be seen.
    static func canShowFeedback(on view: NSView?) -> Bool {
        guard let view, let window = view.window else { return false }
        return window.isVisible && !view.isHiddenOrHasHiddenAncestor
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
        guard isUsableAnchor(anchor, for: item), let anchor else { return .blocked(.anchorUnavailable) }
        switch resolve(item, in: tray) {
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

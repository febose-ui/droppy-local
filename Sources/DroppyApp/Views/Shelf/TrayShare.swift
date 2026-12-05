import AppKit

/// The tray tile's system-share entry point. `ShareLink` captured
/// `item.url` when the menu was built, so a file moved or replaced
/// afterwards would share the stale path; this resolves the live row and
/// verifies its identity at tap time, then presents the standard macOS
/// sharing picker anchored to the tile.
@MainActor
enum TrayShare {
    /// The URL a share/preview action may use right now: the live row
    /// re-read from the store (a relink's new path, never the rendered
    /// snapshot), still present and identity-verified. Nil means nothing
    /// may be dispatched.
    static func verifiedURL(for item: ShelfTrayStore.Item, in tray: ShelfTrayStore) -> URL? {
        guard let live = tray.items.first(where: { $0.id == item.id }),
              !live.isMissing() else { return nil }
        return live.url
    }

    /// Present the share UI for the currently verified file only.
    /// `present` is injectable so tests capture the URL without showing a
    /// real picker; production shows `NSSharingServicePicker` — the same
    /// system share sheet `ShareLink` used — anchored below the tile.
    /// Once the OS accepts a valid URL, what a recipient does with it is
    /// outside the app's control.
    static func share(item: ShelfTrayStore.Item, in tray: ShelfTrayStore, anchor: NSView,
                      present: (URL, NSView) -> Void = { url, view in
                          let picker = NSSharingServicePicker(items: [url])
                          picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
                      }) {
        guard let url = verifiedURL(for: item, in: tray) else { return }
        present(url, anchor)
    }
}

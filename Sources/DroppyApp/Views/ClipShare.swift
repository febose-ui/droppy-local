import AppKit
import SwiftUI

/// Share… for a file clip, decided when it is chosen rather than when the
/// context menu was built. A `ShareLink` captured its URLs as the menu
/// opened, so a file moved, deleted or replaced while the menu stayed open
/// was still handed to the share sheet. This looks the clip up again by id,
/// verifies every file's identity (`ClipboardItem.verifiedFileURLs`) and
/// only then presents the system picker, once, from a live anchor on the
/// clip's card. The same shape as `TrayShare`, without touching tray models.
@MainActor
enum ClipShare {
    enum Blocked: Error, Equatable {
        /// The clip is still there but a file is gone or isn't the one copied.
        case missing
        /// The clip is no longer in Clips.
        case removed
        /// The card's anchor is gone, hidden, or belongs to another clip.
        case anchorUnavailable
        /// The clip's files verified, but the OS refused the AirDrop handoff.
        case nearbyUnavailable
    }

    enum Outcome: Equatable {
        case presented
        case blocked(Blocked)
    }

    /// The live clip's files right now, all verified, or why not. Clips
    /// that aren't files have nothing to share here.
    static func resolve(_ menuItem: ClipboardItem, in clipboard: ClipboardService) -> Result<[URL], Blocked> {
        guard let live = clipboard.items.first(where: { $0.id == menuItem.id }) else { return .failure(.removed) }
        guard let urls = live.verifiedFileURLs(using: clipboard.fileProbe) else { return .failure(.missing) }
        return .success(urls)
    }

    /// Anchor first, identities last, then `present` exactly once with
    /// every file of the clip. Injectable so tests capture what would be
    /// shown; production shows `NSSharingServicePicker`, the sheet
    /// `ShareLink` used.
    @discardableResult
    static func share(_ menuItem: ClipboardItem, in clipboard: ClipboardService, anchor: NSView?,
                      present: @MainActor ([URL], NSView) -> Void = showPicker) -> Outcome {
        guard isUsableAnchor(anchor, for: menuItem.id), let anchor else { return .blocked(.anchorUnavailable) }
        switch resolve(menuItem, in: clipboard) {
        case .failure(let reason): return .blocked(reason)
        case .success(let urls):
            present(urls, anchor)
            return .presented
        }
    }

    static func showPicker(_ urls: [URL], _ view: NSView) {
        let picker = NSSharingServicePicker(items: urls)
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    /// Nearby share (AirDrop): looks the clip up by id, verifies every file's
    /// identity live on disk (all-or-none for groups), and hands off to AirDrop.
    /// Returns `.blocked(.nearbyUnavailable)` when the files are valid but the
    /// OS refuses AirDrop, so the caller can show actionable feedback without
    /// marking the clip Missing or claiming transfer success on handoff.
    @discardableResult
    static func shareNearby(
        _ menuItem: ClipboardItem,
        in clipboard: ClipboardService,
        perform: @MainActor ([URL]) -> Bool = { NearbyShare.share($0) }
    ) -> Outcome {
        switch resolve(menuItem, in: clipboard) {
        case .failure(let reason): return .blocked(reason)
        case .success(let urls): return perform(urls) ? .presented : .blocked(.nearbyUnavailable)
        }
    }

    /// The Clips message for a blocked file action.
    static func feedback(for reason: Blocked) -> (title: String, symbol: String, tint: String) {
        switch reason {
        case .missing, .removed:
            return (L10n.s("A file is missing. Check its location in Finder."), "doc.badge.ellipsis", DroppyUI.amberHex)
        case .anchorUnavailable:
            return (L10n.s("Couldn't open Share here. Try again."), "square.and.arrow.up", DroppyUI.amberHex)
        case .nearbyUnavailable:
            return (L10n.s("AirDrop isn't available right now. Check Wi-Fi and Bluetooth, then try again."),
                    "wifi.exclamationmark", DroppyUI.amberHex)
        }
    }

    static func announce(_ reason: Blocked) {
        let msg = feedback(for: reason)
        LiveActivityCenter.shared.announce(msg.title, symbol: msg.symbol, tint: msg.tint)
    }

    /// In a visible window, not hidden, and armed for this clip.
    static func isUsableAnchor(_ view: NSView?, for id: UUID) -> Bool {
        guard let view, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return false }
        if let anchor = view as? AnchorView, anchor.clipID != id { return false }
        return true
    }

    // MARK: - Live anchor

    /// A plain view behind a clip card, recording which clip it draws.
    final class AnchorView: NSView {
        var clipID: UUID?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Card anchors by clip id, held weakly; a view not on screen any more
    /// simply fails `isUsableAnchor`.
    @MainActor
    final class Anchors {
        private var views: [UUID: WeakView] = [:]
        private struct WeakView { weak var view: AnchorView? }

        func register(_ view: AnchorView, for id: UUID) {
            views = views.filter { $0.value.view != nil && $0.value.view !== view }
            views[id] = WeakView(view: view)
        }

        func view(for id: UUID) -> AnchorView? {
            guard let view = views[id]?.view, view.clipID == id else { return nil }
            return view
        }
    }

    /// Put behind a clip card so Share… has something real to anchor to.
    struct Anchor: NSViewRepresentable {
        let clipID: UUID
        let anchors: Anchors

        func makeNSView(context: Context) -> AnchorView {
            let view = AnchorView()
            update(view)
            return view
        }

        func updateNSView(_ view: AnchorView, context: Context) { update(view) }

        private func update(_ view: AnchorView) {
            view.clipID = clipID
            anchors.register(view, for: clipID)
        }
    }
}

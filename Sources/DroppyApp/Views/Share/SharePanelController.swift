import AppKit
import SwiftUI

/// Presents the local share sheet. Real call sites are the tray tile's and a
/// clip's "Share with Droppy…" menu actions; before them the sheet only
/// existed for its snapshot fixture. The panel is floating and closes through
/// the sheet's own button.
@MainActor
final class SharePanelController {
    static let shared = SharePanelController()

    private let panel = LazyContentPanel()
    /// The last selection the sheet was asked to present, so a wiring test
    /// can see what a call site handed it without driving a window.
    private(set) var lastPresented: [ShareItem] = []

    /// File rows call through here: URLs become `ShareItem`s the same way the
    /// snapshot fixture builds them.
    func show(urls: [URL]) {
        show(items: urls.map(ShareItem.init(url:)))
    }

    func show(items: [ShareItem]) {
        lastPresented = items
        // Unmount any existing ShareSheet first so re-showing while open
        // builds the view for the newly selected items instead of reusing
        // the stale selection.
        panel.unmountContent()
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let size = Self.contentSize()
        panel.makeContent = { [weak self] in
            let host = NSHostingView(rootView: ShareSheet(items: items) { self?.dismiss() })
            host.frame = NSRect(origin: .zero, size: size)
            return host
        }
        panel.setContentSize(size)
        panel.center()
        panel.orderFrontRegardless()
    }

    /// The panel wraps the sheet's scaled width plus its insets, and grows in
    /// height with the type scale so the file list keeps useful rows visible.
    static func contentSize(scale: CGFloat = DroppyUI.typeScale) -> NSSize {
        let s = DroppyUI.windowScale(scale)
        return NSSize(width: ShareSheet.sheetWidth(scale: s) + 36, height: 430 * s)
    }

    func dismiss() {
        panel.orderOut(nil)
    }
}

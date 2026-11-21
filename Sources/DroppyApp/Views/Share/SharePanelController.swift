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
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.makeContent = { [weak self] in
            let host = NSHostingView(rootView: ShareSheet(items: items) { self?.dismiss() })
            host.frame = NSRect(x: 0, y: 0, width: 396, height: 430)
            return host
        }
        panel.setContentSize(NSSize(width: 396, height: 430))
        panel.center()
        panel.orderFrontRegardless()
    }

    func dismiss() {
        panel.orderOut(nil)
    }
}

import AppKit
import SwiftUI

/// Owns the Transform sheet's panel. The content view is built on show and
/// released on close, so an unused transform UI holds no live view tree.
@MainActor
final class TransformWindowController: NSObject, NSWindowDelegate {
    static let shared = TransformWindowController()
    private var panel: NSPanel?

    func show(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if panel == nil {
            let frame = NSRect(x: 0, y: 0, width: 480, height: 560)
            let panel = NSPanel(
                contentRect: frame,
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.title = L10n.s("Transform")
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.level = .floating
            panel.delegate = self
            panel.center()
            self.panel = panel
        }
        let sheet = TransformSheet(urls: urls) { [weak self] in self?.close() }
        panel?.contentViewController = NSHostingController(rootView: sheet)
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        panel?.performClose(nil)
    }

    func windowWillClose(_ notification: Notification) {
        panel?.contentViewController = nil
        panel = nil
    }
}

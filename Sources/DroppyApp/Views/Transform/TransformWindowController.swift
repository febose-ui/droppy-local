import AppKit
import SwiftUI

/// Owns the Transform sheet's panel. The content view is built on show and
/// released on close, so an unused transform UI holds no live view tree.
@MainActor
final class TransformWindowController: NSObject, NSWindowDelegate {
    static let shared = TransformWindowController()
    private var panel: NSPanel?

    /// Builds the sheet panel without ordering it. Tests and the isolated
    /// runtime probe use this seam so the real close lifecycle can run without
    /// putting a window on the owner's desktop.
    @discardableResult
    func prepare(_ urls: [URL]) -> NSPanel? {
        guard !urls.isEmpty else { return nil }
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
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isMovableByWindowBackground = true
            panel.level = .floating
            panel.delegate = self
            self.panel = panel
        }
        let sheet = TransformSheet(urls: urls) { [weak self] in self?.close() }
        panel?.contentViewController = NSHostingController(rootView: sheet)
        return panel
    }

    func show(_ urls: [URL]) {
        guard let panel = prepare(urls) else { return }
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        let closing = panel
        panel = nil
        closing?.delegate = nil
        closing?.contentViewController = nil
    }
}

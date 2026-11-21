import AppKit
import SwiftUI

/// Presents the public AppKit share picker from an explicit click. Anchoring
/// to the clicked view keeps the menu where the user expects it.
enum NativeShare {
    @MainActor
    static func present(items: [Any], from view: NSView) {
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }
}

/// A SwiftUI-facing button that gives AppKit a real `NSView` to anchor the
/// share picker to. Visual styling is applied by the surrounding SwiftUI
/// surface (`.notchSurface()`), so this button stays borderless.
struct NativeShareButton: NSViewRepresentable {
    let items: [Any]
    let title: String
    var isEnabled = true

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.bezelStyle = .rounded
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        button.contentTintColor = .white
        button.setAccessibilityLabel(title)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.items = items
        button.title = title
        button.isEnabled = isEnabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(items: items) }

    @MainActor
    final class Coordinator: NSObject {
        var items: [Any]
        /// The picker retains itself while its menu is open; keeping a strong
        /// reference here also covers the moment right after the click.
        private var picker: NSSharingServicePicker?

        init(items: [Any]) { self.items = items }

        @objc func share(_ sender: NSButton) {
            let picker = NSSharingServicePicker(items: items)
            self.picker = picker
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}

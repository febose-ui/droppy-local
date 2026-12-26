import AppKit

/// A panel whose SwiftUI content exists only while it is on screen. Hidden
/// panels (Basket, floating player, menu popup) otherwise keep a whole view
/// tree alive, and that tree keeps redrawing for data no one can see: the
/// floating player re-rendered on every music poll while hidden. State lives
/// in the models and stores, so rebuilding on show loses nothing.
class LazyContentPanel: NSPanel {
    /// Builds the content view; called each time the panel is shown.
    var makeContent: (() -> NSView)?
    private(set) var isContentMounted = false

    /// Builds the content now, e.g. to measure it before showing.
    func mountContent() {
        guard !isContentMounted, let makeContent else { return }
        let view = makeContent()
        view.autoresizingMask = [.width, .height]
        contentView = view
        isContentMounted = true
    }

    func unmountContent() {
        guard isContentMounted else { return }
        isContentMounted = false
        contentView = NSView()
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        AppRuntime.isIsolated ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func orderFrontRegardless() {
        mountContent()
        super.orderFrontRegardless()
    }

    override func orderBack(_ sender: Any?) {
        mountContent()
        super.orderBack(sender)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        mountContent()
        super.makeKeyAndOrderFront(sender)
    }

    override func orderFront(_ sender: Any?) {
        mountContent()
        super.orderFront(sender)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        unmountContent()
    }

    override func close() {
        unmountContent()
        super.close()
    }
}

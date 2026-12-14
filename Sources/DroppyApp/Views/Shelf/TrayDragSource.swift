import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The drag-source representable for tray tiles — keeps AppKit drag
/// mechanics out of the tile view. Split from TrayFileTile.
struct TrayDragSource: NSViewRepresentable {
    /// Drags started here, so the Basket doesn't answer the app's own.
    @MainActor static var activeDrags = 0

    let url: URL
    var additionalURLs: [URL] = []
    var onClick: (() -> Void)? = nil
    /// Called whenever a drag this view started ends, with the operation the
    /// destination chose (`.none` when cancelled). Optional so every existing
    /// caller keeps its current behaviour untouched.
    var onDragEnded: ((NSDragOperation) -> Void)? = nil
    /// False while the recorded file is missing: no drag, no Quick Look.
    var fileAvailable = true
    /// Fresh URL resolution at action time. When set, drag/Quick Look and
    /// accessibility actions ask it *now* instead of trusting the
    /// render-time `url`/`additionalURLs` snapshot — a file moved or
    /// replaced on disk after the tile rendered must not be dispatched.
    /// An empty result means "nothing may be dispatched".
    var urlProvider: (() -> [URL])? = nil
    /// Called once with the backing view so transient UI (the share
    /// picker) can anchor to the tile itself.
    var onSourceView: ((SourceView) -> Void)? = nil
    /// The tray row this surface acts for, so transient UI never anchors
    /// to a view armed for a different row.
    var itemID: UUID? = nil
    /// The tile's current notice, read as this surface's accessibility help
    /// while it shows.
    var noticeHelp: String? = nil
    let onDelivered: () -> Void

    /// A stable box the tile keeps in @State: the representable fires
    /// `onSourceView` once, and storing the view here must not itself
    /// trigger view updates.
    final class SourceViewBox {
        weak var view: SourceView?
    }

    func makeNSView(context: Context) -> SourceView {
        let view = SourceView()
        view.representedItemID = itemID
        onSourceView?(view)
        return view
    }

    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.additionalURLs = additionalURLs
        view.onClick = onClick
        view.fileAvailable = fileAvailable
        view.urlProvider = urlProvider
        view.representedItemID = itemID
        view.setAccessibilityRole(.button)
        if additionalURLs.isEmpty {
            view.setAccessibilityLabel(fileAvailable
                                       ? L10n.f("Preview %@", url.lastPathComponent)
                                       : L10n.f("Missing file %@", url.lastPathComponent))
        } else {
            view.setAccessibilityLabel(L10n.f("Copy %lld files", additionalURLs.count + 1))
        }
        view.setAccessibilityHelp(noticeHelp ?? (fileAvailable
                                  ? L10n.s("Press Space for Quick Look. Drag to copy this file.")
                                  : L10n.s("This file is missing. Choose Locate File… from the menu.")))
        view.onDelivered = onDelivered
        view.onDragEnded = onDragEnded
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var additionalURLs: [URL] = []
        var onClick: (() -> Void)?
        var fileAvailable = true
        var urlProvider: (() -> [URL])?
        var representedItemID: UUID?
        var onDelivered: (() -> Void)?
        var onDragEnded: ((NSDragOperation) -> Void)?
        private var mouseDown: NSEvent?
        /// The island can collapse mid-drag; stay alive to hear how it ended.
        private var keepAlive: SourceView?

        /// The URLs an action may dispatch right now. A provider re-verifies
        /// availability (and path) at the moment of the gesture instead of
        /// trusting what the tile looked like when it last rendered; without
        /// one, the render-time `fileAvailable`/URLs decide as before.
        func actionURLs() -> [URL] {
            if let urlProvider { return urlProvider() }
            guard fileAvailable, let url else { return [] }
            return [url] + additionalURLs
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override var needsPanelToBecomeKey: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            mouseDown = event
        }
        override func mouseUp(with event: NSEvent) {
            let clicked = mouseDown != nil && Self.isClick(in: bounds, at: convert(event.locationInWindow, from: nil))
            mouseDown = nil
            if clicked { onClick?() }
        }

        /// `bounds.contains` skips the rect's right column and top row (the
        /// max-X and max-Y edges), so a release landing exactly there silently
        /// did nothing. The shared `pointerHolds` is inclusive on every edge.
        static func isClick(in bounds: NSRect, at point: NSPoint) -> Bool {
            NotchPanel.pointerHolds(point, frame: bounds, margin: 0)
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36, let onClick { onClick() }
            else if event.keyCode == 49, let url = actionURLs().first { FilePreviewWindow.shared.show(url) }
            else { super.keyDown(with: event) }
        }
        override func accessibilityPerformPress() -> Bool {
            if let onClick { onClick(); return true }
            guard let url = actionURLs().first else { return false }
            FilePreviewWindow.shared.show(url)
            return true
        }

        override func mouseDragged(with event: NSEvent) {
            let urls = actionURLs()
            guard let start = mouseDown, !urls.isEmpty,
                  hypot(event.locationInWindow.x - start.locationInWindow.x,
                        event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
            mouseDown = nil
            let items = Self.draggingItems(urls: urls, bounds: bounds,
                image: NSWorkspace.shared.icon(forFile: urls[0].path))
            keepAlive = self
            TrayDragSource.activeDrags += 1
            let session = beginDraggingSession(with: items, event: event, source: self)
            if items.count > 1 { session.draggingFormation = .stack }
        }

        /// One dragging item per distinct file, so a repeated path never drags twice.
        static func draggingItems(urls: [URL], bounds: NSRect, image: NSImage) -> [NSDraggingItem] {
            var seen = Set<URL>()
            return urls.filter { seen.insert($0).inserted }.map { url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                item.setDraggingFrame(NSRect(x: (bounds.width - 44) / 2, y: bounds.height - 48, width: 44, height: 44), contents: image)
                return item
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .generic]
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation != [] { onDelivered?() }
            // New callers can inspect the real operation; existing ones leave
            // this nil, so their delivery behaviour is unchanged.
            onDragEnded?(operation)
            TrayDragSource.activeDrags -= 1
            keepAlive = nil
        }
    }
}

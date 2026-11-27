import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

struct TrayFileTile: View {
    let item: ShelfTrayStore.Item
    @ObservedObject var tray: ShelfTrayStore
    var isSelected = false
    var onSelect: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 44, height: 44)
                .overlay(alignment: .topLeading) {
                    if item.copyFailed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                }
            Text(item.name)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 66)
        }
        .frame(width: 72, height: 78)
        .background(isSelected ? DroppyUI.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? DroppyUI.accent : .clear, lineWidth: 1.5)
        }
        .overlay {
            TrayDragSource(url: item.url, onClick: onSelect, onDragEnded: { operation in
                tray.clearAfterDelivery(operation)
            }) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) { tray.removeAfterDrag(item) }
            }
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white, DroppyUI.accent)
                    .padding(3)
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering || item.pinned {
                HStack(spacing: 4) {
                    Button { tray.togglePin(id: item.id) } label: {
                        Image(systemName: item.pinned ? "pin.fill" : "pin")
                            .font(.system(size: 11))
                            .foregroundStyle(item.pinned ? DroppyUI.amber : .white.opacity(0.8))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(item.pinned ? L10n.s("Unpin · keep through retention") : L10n.s("Pin · keep through retention"))
                    .accessibilityLabel(item.pinned ? L10n.f("Unpin %@", item.name) : L10n.f("Pin %@", item.name))
                    if hovering {
                        Button { tray.remove(item) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help(L10n.s("Remove from Basket"))
                    }
                }
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(item.pinned ? L10n.s("Unpin") : L10n.s("Pin")) { tray.togglePin(id: item.id) }
            if let folderID = item.folderID,
               let folder = tray.folders.first(where: { $0.id == folderID }),
               tray.pinnedFolders.contains(folder.path) {
                Button(L10n.s("Stop keeping folder")) { tray.togglePinnedFolder(folder.path) }
            } else if let folderID = item.folderID,
                      let folder = tray.folders.first(where: { $0.id == folderID }) {
                Button(L10n.s("Keep folder")) { tray.togglePinnedFolder(folder.path) }
            }
            Divider()
            Button(L10n.s("Quick Look")) { FilePreviewWindow.shared.show(item.url) }
            ShareLink(item: item.url) { Label(L10n.s("Share…"), systemImage: "square.and.arrow.up") }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [item.url]) }
            Divider()
            Button(L10n.s("Remove from Basket"), role: .destructive) { tray.remove(item) }
        }
        .help(item.copyFailed
              ? Text(L10n.f("Couldn’t make a private copy of %@", item.name))
              : Text(item.path))
    }
}

/// An AppKit drag rather than `.onDrag`, which can't say whether the file
/// actually landed somewhere. Auto-remove needs to know.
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
    let onDelivered: () -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.additionalURLs = additionalURLs
        view.onClick = onClick
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(additionalURLs.isEmpty
                                   ? L10n.f("Preview %@", url.lastPathComponent)
                                   : L10n.f("Copy %lld files", additionalURLs.count + 1))
        view.setAccessibilityHelp(L10n.s("Press Space for Quick Look. Drag to copy this file."))
        view.onDelivered = onDelivered
        view.onDragEnded = onDragEnded
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var additionalURLs: [URL] = []
        var onClick: (() -> Void)?
        var onDelivered: (() -> Void)?
        var onDragEnded: ((NSDragOperation) -> Void)?
        private var mouseDown: NSEvent?
        /// The island can collapse mid-drag; stay alive to hear how it ended.
        private var keepAlive: SourceView?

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
            else if event.keyCode == 49, let url { FilePreviewWindow.shared.show(url) }
            else { super.keyDown(with: event) }
        }
        override func accessibilityPerformPress() -> Bool {
            if let onClick { onClick(); return true }
            guard let url else { return false }
            FilePreviewWindow.shared.show(url)
            return true
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDown, let url,
                  hypot(event.locationInWindow.x - start.locationInWindow.x,
                        event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
            mouseDown = nil
            let items = Self.draggingItems(urls: [url] + additionalURLs, bounds: bounds,
                image: NSWorkspace.shared.icon(forFile: url.path))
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

import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

struct ShelfTrayPage: View {
    @ObservedObject var tray: ShelfTrayStore

    private let dashed = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        ZStack(alignment: .topLeading) {
            dashed
                .stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .frame(width: 356, height: 94.5)
                .overlay {
                    if tray.items.isEmpty { emptyState } else { files }
                }
                .offset(x: 16.5, y: 42.5)
        }
        .frame(width: ShelfPage.tray.size.width, height: ShelfPage.tray.size.height, alignment: .topLeading)
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "tray.fill")
                .font(.system(size: 21))
            Text("Tray")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.45))
    }

    private var files: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tray.items) { TrayFileTile(item: $0, tray: tray) }
            }
            .padding(.horizontal, 12)
        }
        .frame(width: 350, height: 90)
        .clipShape(dashed)
    }
}

struct TrayFileTile: View {
    let item: ShelfTrayStore.Item
    @ObservedObject var tray: ShelfTrayStore
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 44, height: 44)
            Text(item.name)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 66)
        }
        .frame(width: 72, height: 78)
        .overlay {
            TrayDragSource(url: item.url) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) { tray.removeAfterDrag(item) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { tray.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(DroppyPressStyle())
                .help("Remove from tray")
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Quick Look") { FilePreviewWindow.shared.show(item.url) }
            ShareLink(item: item.url) { Label("Share…", systemImage: "square.and.arrow.up") }
            Divider()
            Button("Remove from Tray", role: .destructive) { tray.remove(item) }
        }
        .help(item.path)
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
    let onDelivered: () -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.additionalURLs = additionalURLs
        view.onClick = onClick
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(additionalURLs.isEmpty ? "Preview " + url.lastPathComponent : "Copy \(additionalURLs.count + 1) files")
        view.setAccessibilityHelp("Press Space for Quick Look. Drag to copy this file.")
        view.onDelivered = onDelivered
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var additionalURLs: [URL] = []
        var onClick: (() -> Void)?
        var onDelivered: (() -> Void)?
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
            let clicked = mouseDown != nil && bounds.contains(convert(event.locationInWindow, from: nil))
            mouseDown = nil
            if clicked { onClick?() }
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

        static func draggingItems(urls: [URL], bounds: NSRect, image: NSImage) -> [NSDraggingItem] {
            urls.map { url in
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
            TrayDragSource.activeDrags -= 1
            keepAlive = nil
        }
    }
}

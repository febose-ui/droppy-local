import AppKit
import SwiftUI

/// A small stand-alone editor for a screenshot. It is presented from the HUD's
/// Annotate button through `MarkupEditorWindowController`, so the island itself
/// never has to grow to fit a canvas.
public struct MarkupEditorView: View {
    public let baseImage: NSImage
    public let suggestedName: String
    public let onCancel: () -> Void
    public let onSave: (NSImage) -> Void

    @State private var tool: MarkupStroke.Tool = .arrow
    @State private var strokes: [MarkupStroke] = []
    @State private var rendered: NSImage?
    @State private var draftStart: CGPoint?
    @State private var draftEnd: CGPoint = .zero
    @State private var label = ""

    public init(baseImage: NSImage, suggestedName: String,
                onCancel: @escaping () -> Void, onSave: @escaping (NSImage) -> Void) {
        self.baseImage = baseImage
        self.suggestedName = suggestedName
        self.onCancel = onCancel
        self.onSave = onSave
    }

    public var body: some View {
        VStack(spacing: 12) {
            toolbar

            ZStack {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .fill(DroppyUI.Palette.canvasBlack)
                GeometryReader { geo in
                    canvas(geo: geo)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }

            HStack {
                Text(tool == .text
                     ? L10n.s("Drag on the image to place a label.")
                     : L10n.s("Drag on the image to draw."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer(minLength: 8)
                Button(L10n.s("Cancel")) { onCancel() }
                    .buttonStyle(DroppyPressStyle())
                Button(L10n.s("Copy")) {
                    AppRuntime.clipboard.clearContents()
                    AppRuntime.clipboard.writeObjects([rendered ?? baseImage])
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Copy the image with your annotations"))
                Button(L10n.s("Save")) {
                    onSave(rendered ?? baseImage)
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .background(DroppyUI.window)
        .onAppear { if rendered == nil { reRender() } }
    }

    // MARK: Canvas

    private func canvas(geo: GeometryProxy) -> some View {
        let imageSize = baseImage.size
        return ZStack {
            Image(nsImage: rendered ?? baseImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: geo.size.width, height: geo.size.height)

            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let point = MarkupCanvasLayout.imagePoint(for: value.location,
                                                                      viewSize: geo.size, imageSize: imageSize)
                            if draftStart == nil { draftStart = point }
                            draftEnd = point
                        }
                        .onEnded { value in
                            let point = MarkupCanvasLayout.imagePoint(for: value.location,
                                                                      viewSize: geo.size, imageSize: imageSize)
                            commit(at: point, imageSize: imageSize)
                        }
                )
        }
    }

    private func commit(at point: CGPoint, imageSize: CGSize) {
        guard let start = draftStart else { return }
        if tool == .text {
            let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                strokes.append(MarkupStroke(tool: .text, start: point, end: point, text: value))
            }
            label = ""
        } else {
            var stroke = MarkupStroke(tool: tool, start: start, end: point)
            stroke.bounds = CGRect(origin: .zero, size: imageSize)
            strokes.append(stroke)
        }
        draftStart = nil
        reRender()
    }

    private func reRender() {
        guard let cg = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // Strokes come from the fitted view in the base image's point space;
        // the renderer works in CGImage pixels. Retina captures have a 2×
        // CGImage, so scale before drawing or every annotation lands at half
        // size and half position. File-backed screenshots are 1× and pass
        // through unchanged.
        let pixelStrokes = MarkupCanvasLayout.pixelStrokes(
            strokes, from: baseImage.size,
            to: CGSize(width: cg.width, height: cg.height))
        guard let result = MarkupRenderer.rendered(cg, strokes: pixelStrokes) else { return }
        rendered = NSImage(cgImage: result, size: baseImage.size)
    }

    private func undo() {
        strokes = MarkupHistory.undo(strokes)
        reRender()
    }

    private func clear() {
        strokes = MarkupHistory.clear(strokes)
        reRender()
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            ForEach(MarkupStroke.Tool.allCases, id: \.self) { item in
                Button {
                    tool = item
                } label: {
                    Image(systemName: item.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tool == item ? Color.black : DroppyUI.text)
                        .frame(width: 30, height: 26)
                        .background(
                            (tool == item ? Color.white : Color.white.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(DroppyPressStyle())
                .help(item.help)
                .accessibilityLabel(item.label)
            }

            if tool == .text {
                TextField(L10n.s("Label"), text: $label)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
            }

            Spacer(minLength: 4)

            Button(L10n.s("Undo")) { undo() }
                .buttonStyle(DroppyPressStyle())
                .disabled(strokes.isEmpty)
            Button(L10n.s("Clear")) { clear() }
                .buttonStyle(DroppyPressStyle())
                .disabled(strokes.isEmpty)
        }
        .padding(8)
        .notchSurface()
    }
}

/// Presents the editor in its own window. The HUD stays a small pill; the
/// annotated result is handed back for the monitor to save at a unique path.
@MainActor
public final class MarkupEditorWindowController: NSObject {
    public static let shared = MarkupEditorWindowController()

    private var window: NSWindow?

    public func show(image: NSImage, suggestedName: String = "Screenshot",
                     onSave: @escaping (NSImage) -> Void) {
        let editor = MarkupEditorView(
            baseImage: image,
            suggestedName: suggestedName,
            onCancel: { [weak self] in self?.close() },
            onSave: { [weak self] annotated in
                onSave(annotated)
                self?.close()
            }
        )
        let hosting = NSHostingController(rootView: editor)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.f("Annotate · %@", suggestedName)
        window.contentViewController = hosting
        window.minSize = NSSize(width: 480, height: 380)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    public func close() {
        window?.close()
        window = nil
    }
}

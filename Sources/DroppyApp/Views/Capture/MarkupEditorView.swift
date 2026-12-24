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

            if tool == .text {
                labelBar
            }

            canvasSurface

            footer
        }
        .padding(16)
        .background(DroppyUI.window)
        .onAppear { if rendered == nil { reRender() } }
    }

    // MARK: Canvas

    private var canvasAspect: CGFloat {
        let size = baseImage.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return 1 }
        return size.width / size.height
    }

    /// The canvas is exactly as large as the image's aspect ratio allows, so the
    /// black surface hugs the screenshot and every drag starts on a pixel that
    /// exists. The outer frame keeps the surface centred in whatever space the
    /// window leaves.
    private var canvasSurface: some View {
        GeometryReader { geo in
            canvas(geo: geo)
        }
        .aspectRatio(canvasAspect, contentMode: .fit)
        .background(DroppyUI.Palette.canvasBlack)
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.s("Annotate screenshot"))
        .accessibilityHint(L10n.s("Drag on the image to draw."))
    }

    private func canvas(geo: GeometryProxy) -> some View {
        let imageSize = baseImage.size
        return ZStack {
            Image(nsImage: rendered ?? baseImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: geo.size.width, height: geo.size.height)

            draftOverlay(geo: geo, imageSize: imageSize)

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

    @ViewBuilder
    private func draftOverlay(geo: GeometryProxy, imageSize: CGSize) -> some View {
        if let start = draftStart {
            let from = viewPoint(start, imageSize: imageSize, viewSize: geo.size)
            let to = viewPoint(draftEnd, imageSize: imageSize, viewSize: geo.size)
            let tint = draftTint

            switch tool {
            case .arrow:
                Path { path in
                    path.move(to: from)
                    path.addLine(to: to)
                    let head = MarkupGeometry.arrowHead(tip: draftEnd, from: start)
                    path.move(to: viewPoint(head.left, imageSize: imageSize, viewSize: geo.size))
                    path.addLine(to: to)
                    path.addLine(to: viewPoint(head.right, imageSize: imageSize, viewSize: geo.size))
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            case .rectangle:
                Path(viewRect(from, to))
                    .stroke(tint, lineWidth: 2)
            case .highlight:
                Path(viewRect(from, to))
                    .fill(tint.opacity(0.28))
            case .blur, .pixelate:
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .path(in: viewRect(from, to))
                    .stroke(tint,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            case .text:
                Circle()
                    .stroke(tint, lineWidth: 2)
                    .frame(width: 10, height: 10)
                    .position(to)
            }
        }
    }

    /// The committed strokes render in `MarkupColor.accent`; the live draft
    /// uses the same blue so the preview and result read as one action.
    private var draftTint: Color {
        Color(red: 0.20, green: 0.45, blue: 0.98)
    }

    /// Maps image-point coordinates back into the fitted view for the live
    /// draft. The renderer still draws the committed stroke from the image's
    /// own point space, so preview and result line up.
    private func viewPoint(_ point: CGPoint, imageSize: CGSize, viewSize: CGSize) -> CGPoint {
        let scale = MarkupCanvasLayout.fitScale(viewSize: viewSize, imageSize: imageSize)
        guard scale > 0 else { return .zero }
        let drawn = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let originX = (viewSize.width - drawn.width) / 2
        let originY = (viewSize.height - drawn.height) / 2
        return CGPoint(x: originX + point.x * scale, y: originY + point.y * scale)
    }

    private func viewRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
               width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func clamped(_ point: CGPoint, to imageSize: CGSize) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), imageSize.width),
                y: min(max(point.y, 0), imageSize.height))
    }

    private func commit(at rawPoint: CGPoint, imageSize: CGSize) {
        guard let rawStart = draftStart else { return }
        let point = clamped(rawPoint, to: imageSize)
        if tool == .text {
            let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                strokes.append(MarkupStroke(tool: .text, start: point, end: point, text: value))
            }
            label = ""
        } else {
            let start = clamped(rawStart, to: imageSize)
            var stroke = MarkupStroke(tool: tool, start: start, end: point)
            stroke.bounds = CGRect(origin: .zero, size: imageSize)
            strokes.append(stroke)
        }
        draftStart = nil
        draftEnd = .zero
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
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(tool == item ? Color.black : DroppyUI.text)
                        .frame(width: 32, height: 28)
                        .background(
                            (tool == item ? Color.white : Color.white.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(item == .text ? L10n.s("Drag on the image to place a label.") : item.help)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(tool == item ? .isSelected : [])
            }

            Spacer(minLength: 8)

            toolbarAction(L10n.s("Undo"), icon: "arrow.uturn.backward",
                          enabled: !strokes.isEmpty, action: undo)
            toolbarAction(L10n.s("Clear"), icon: "trash",
                          enabled: !strokes.isEmpty, action: clear)
        }
        .padding(8)
        .notchSurface()
    }

    private func toolbarAction(_ title: String, icon: String, enabled: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(enabled ? DroppyUI.text : DroppyUI.textTertiary)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Color.white.opacity(enabled ? 0.08 : 0.03),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .help(title)
    }

    // MARK: Label and footer

    private var labelBar: some View {
        HStack(spacing: 8) {
            TextField(L10n.s("Label"), text: $label)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 140, idealWidth: 220, maxWidth: 260, minHeight: 24, idealHeight: 24, maxHeight: 24)
                .accessibilityLabel(L10n.s("Label"))

            Text(L10n.s("Drag on the image to place a label."))
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(L10n.s("Drag on the image to place a label."))

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .notchSurface()
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if tool != .text {
                Text(L10n.s("Drag on the image to draw."))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }

            Spacer(minLength: 8)

            footerButton(L10n.s("Cancel")) { onCancel() }
                .keyboardShortcut(.cancelAction)

            footerButton(L10n.s("Copy")) {
                AppRuntime.clipboard.clearContents()
                AppRuntime.clipboard.writeObjects([rendered ?? baseImage])
            }
            .help(L10n.s("Copy the image with your annotations"))

            footerButton(L10n.s("Save"), prominent: true) {
                onSave(rendered ?? baseImage)
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func footerButton(_ title: String, prominent: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DroppyUI.bodyFont(.semibold))
                .lineLimit(1)
                .foregroundStyle(prominent ? Color.black : DroppyUI.text)
                .padding(.horizontal, 13)
                .frame(height: 28)
                .background(prominent ? Color.white : Color.white.opacity(0.09), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

/// Presents the editor in its own window. The HUD stays a small pill; the
/// annotated result is handed back for the monitor to save at a unique path.
@MainActor
public final class MarkupEditorWindowController: NSObject, NSWindowDelegate {
    public static let shared = MarkupEditorWindowController()

    private(set) var window: NSWindow?

    public func show(image: NSImage, suggestedName: String = "Screenshot",
                     onSave: @escaping (NSImage) -> Void) {
        let window = prepare(image: image, suggestedName: suggestedName, onSave: onSave)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    func prepare(image: NSImage, suggestedName: String = "Screenshot",
                 onSave: @escaping (NSImage) -> Void) -> NSWindow {
        close()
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
        window.minSize = NSSize(width: 560, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        return window
    }

    public func close() {
        guard let closing = window else { return }
        window = nil
        closing.delegate = nil
        closing.orderOut(nil)
        closing.close()
        closing.contentViewController = nil
    }

    public func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        let closing = window
        window = nil
        closing?.delegate = nil
        closing?.contentViewController = nil
    }
}

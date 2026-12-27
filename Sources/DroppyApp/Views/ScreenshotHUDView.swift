import AppKit
import SwiftUI

/// The compact card under the notch for a new screenshot: one preview, one
/// line of status, the actions and a close button. The parent gives it a fixed
/// 480 × 86 slot and keeps `ScreenshotHUDView` itself to 48 pt of content, so
/// nothing here may grow the card taller when a name is long or a translation
/// is wider.
public struct ScreenshotHUDView: View {
    @ObservedObject var monitor = ScreenshotMonitorService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// `ScreenshotMonitorService.isHovered` is a plain property that reschedules
    /// the auto-dismiss; the card mirrors it in state so the hold is visible.
    @State private var holding = false

    public init() {}

    public init(monitor: ScreenshotMonitorService) {
        self.monitor = monitor
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            preview
            info
            closeButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            LiquidGlassPanelSurface(
                cornerRadius: 22,
                veilOpacity: 0.36,
                opaqueFill: DroppyUI.window
            )
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        }
        .onHover { inside in
            monitor.isHovered = inside
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { holding = inside }
        }
        .onDisappear {
            // Leaving the screen while the pointer still rests on the card
            // would otherwise leave the service thinking it is hovered, and
            // every later auto-dismiss would reschedule itself forever.
            monitor.isHovered = false
            holding = false
        }
    }

    // MARK: Preview

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DroppyUI.Palette.hudSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(LiquidGlassRim.card(), lineWidth: 0.75)
                )

            if let img = monitor.latestScreenshot?.image {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 70, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                // A capture whose file could not be decoded is not the same as
                // no capture at all: the warning glyph says so without words.
                Image(systemName: monitor.latestScreenshot == nil ? "photo" : "exclamationmark.triangle")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 72, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    // MARK: Info

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(L10n.s("Screenshot"))
                    .font(DroppyUI.emphasisFont(.bold))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .layoutPriority(2)

                // A long file name, or copied text, gives way to the title
                // instead of pushing the actions or the close button aside.
                Text(detail)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(detailTint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                    .help(monitor.latestScreenshot?.filename ?? L10n.s("Screenshot"))
                    .accessibilityLabel(detailLabel)

                Spacer(minLength: 0)

                if holding {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .help(L10n.s("Paused"))
                        .accessibilityLabel(L10n.s("Paused"))
                        .transition(.opacity)
                }
            }

            ViewThatFits(in: .horizontal) {
                actionRow(.labelled)
                actionRow(.compact)
                actionRow(.iconOnly)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: holding)
    }

    private var detail: String {
        if monitor.isExtractingText { return L10n.s("Reading…") }
        return monitor.annotationNotice
            ?? monitor.latestScreenshot?.extractedText
            ?? monitor.latestScreenshot?.filename
            ?? ""
    }

    private var detailTint: Color {
        if monitor.annotationNotice != nil { return DroppyUI.mint }
        if monitor.isExtractingText { return .white.opacity(0.62) }
        return .white.opacity(0.5)
    }

    /// Recognised text can be a whole paragraph; the card reads a short
    /// confirmation rather than the entire capture.
    private var detailLabel: String {
        let value = detail
        return value.count > 120 ? String(value.prefix(119)) + "\u{2026}" : value
    }

    // MARK: Actions

    private enum ActionRowStyle {
        case labelled
        case compact
        case iconOnly

        /// The icon-only row has to fit a 320 pt window, where the three
        /// actions, the capture menu and Copy share 152 pt; 2 pt gaps leave
        /// a little slack for a wider translation.
        var spacing: CGFloat { self == .iconOnly ? 2 : 6 }
        var showsCopyTitle: Bool { self != .iconOnly }
    }

    @ViewBuilder
    private func actionRow(_ style: ActionRowStyle) -> some View {
        HStack(spacing: style.spacing) {
            if style == .labelled {
                pillButton(textButtonTitle, accessibilityLabel: L10n.s("Copy Text (OCR)")) {
                    monitor.extractText()
                }
                .help(L10n.s("Recognise the text and copy it"))

                pillButton(L10n.s("Annotate"), accessibilityLabel: L10n.s("Annotate screenshot")) {
                    annotate()
                }
                .help(L10n.s("Draw on the screenshot and save a copy"))

                pillButton(L10n.s("Pin"), accessibilityLabel: L10n.s("Pin screenshot")) {
                    monitor.pinScreenshot()
                }
                .help(L10n.s("Keep it pinned in Clipboard history"))
            } else {
                iconActionButton("doc.text", label: L10n.s("Copy Text (OCR)")) {
                    monitor.extractText()
                }
                .help(L10n.s("Recognise the text and copy it"))

                iconActionButton("paintbrush", label: L10n.s("Annotate screenshot")) {
                    annotate()
                }
                .help(L10n.s("Draw on the screenshot and save a copy"))

                iconActionButton("pin.fill", label: L10n.s("Pin screenshot")) {
                    monitor.pinScreenshot()
                }
                .help(L10n.s("Keep it pinned in Clipboard history"))
            }

            captureMenuButton
            copyButton(showsTitle: style.showsCopyTitle)
        }
    }

    // New captures: the area marquee and the window picker.
    private var captureMenuButton: some View {
        Menu {
            Button(L10n.s("Capture area…")) {
                Task { await CaptureCoordinator.shared.captureAreaInteractive() }
            }
            Button(L10n.s("Capture window…")) {
                Task { await CaptureCoordinator.shared.captureWindowInteractive() }
            }
            Divider()
            Button(L10n.s("Open Capture Studio")) {
                CaptureStudioWindowController.shared.show()
            }
        } label: {
            Image(systemName: "camera.viewfinder")
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DroppyUI.whiteForeground(0.85))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .frame(width: 28, height: 28)
        .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.16)
        .fixedSize()
        .help(L10n.s("New capture"))
        .accessibilityLabel(L10n.s("New capture"))
    }

    // Copy button (prominent luminous glass pill)
    private func copyButton(showsTitle: Bool) -> some View {
        Button {
            monitor.copyToPasteboard()
        } label: {
            if showsTitle {
                Text(L10n.s("Copy"))
                    .font(DroppyUI.bodyFont(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(
                        LinearGradient(
                            colors: [.white, Color.white.opacity(0.9)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            } else {
                Image(systemName: "doc.on.doc")
                    .font(DroppyUI.bodyFont(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(
                        LinearGradient(
                            colors: [.white, Color.white.opacity(0.9)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        in: Circle()
                    )
                    .contentShape(Circle())
            }
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Copy screenshot"))
    }

    private var closeButton: some View {
        Button {
            monitor.dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 28, height: 28)
                .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(L10n.s("Close"))
        .accessibilityLabel(L10n.s("Close screenshot preview"))
    }

    private func iconActionButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DroppyUI.whiteForeground(0.88))
                .frame(width: 28, height: 28)
                .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.16)
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }

    private func annotate() {
        guard let item = monitor.latestScreenshot else { return }
        Task { @MainActor in
            guard let image = await monitor.fullResolutionImage(for: item) else { return }
            MarkupEditorWindowController.shared.show(
                image: image,
                suggestedName: item.filename
            ) { annotated in
                let url = monitor.saveAnnotatedCopy(annotated)
                monitor.acceptAnnotation(annotated, url: url)
            }
        }
    }

    private var textButtonTitle: String {
        if monitor.isExtractingText { return L10n.s("Reading…") }
        return monitor.latestScreenshot?.extractedText == nil ? L10n.s("Text") : L10n.s("Copied")
    }

    private func pillButton(_ title: String, accessibilityLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(0.88))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .liquidGlassPill(in: Capsule(), interactive: true, darkVeil: 0.16)
                .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

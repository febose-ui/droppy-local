import AppKit
import SwiftUI

public struct ScreenshotHUDView: View {
    @ObservedObject var monitor = ScreenshotMonitorService.shared

    public init() {}

    public init(monitor: ScreenshotMonitorService) {
        self.monitor = monitor
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // Thumbnail
            ZStack {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .fill(DroppyUI.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                            .strokeBorder(DroppyUI.stroke, lineWidth: 0.5)
                    )

                if let img = monitor.latestScreenshot?.image {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 70, height: 46)
                        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rXS, style: .continuous))
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
            }
            .frame(width: 72, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))

            VStack(alignment: .leading, spacing: DroppyUI.Space.xs) {
                // Text Info
                HStack(spacing: DroppyUI.Space.s) {
                    Text(L10n.s("Screenshot"))
                        .font(DroppyUI.font(.callout, .bold))
                        .foregroundStyle(DroppyUI.text)
                        .fixedSize()

                    Text(monitor.annotationNotice ?? monitor.latestScreenshot?.extractedText ?? monitor.latestScreenshot?.filename ?? "")
                        .font(DroppyUI.font(.micro))
                        .foregroundStyle(monitor.annotationNotice == nil ? DroppyUI.textSecondary : DroppyUI.mint)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }

                // Action Buttons: Text, Annotate, Pin, New capture, Copy
                ViewThatFits(in: .horizontal) {
                    actionRow(.labelled)
                    actionRow(.compact)
                    actionRow(.iconOnly)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Close button
            Button {
                monitor.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(DroppyUI.font(.micro, .bold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(DroppyUI.card, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Close"))
            .accessibilityLabel(L10n.s("Close screenshot preview"))
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, 8)
        .background(
            DroppySurfaceBackdrop(
                mode: .charcoal,
                cornerRadius: DroppyUI.rPanel,
                showsBorder: true
            )
            .shadow(color: .black.opacity(0.6), radius: 16, y: 6)
        )
        .onHover { monitor.isHovered = $0 }
    }

    private enum ActionRowStyle {
        case labelled
        case compact
        case iconOnly

        var spacing: CGFloat { self == .iconOnly ? 4 : 6 }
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
                .font(DroppyUI.font(.caption, .bold))
                .foregroundStyle(DroppyUI.text)
                .frame(width: 28, height: 28)
                .background(DroppyUI.cardRaised, in: Circle())
                .contentShape(Circle())
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.s("New capture"))
        .accessibilityLabel(L10n.s("New capture"))
    }

    // Copy button (prominent white)
    private func copyButton(showsTitle: Bool) -> some View {
        Button {
            monitor.copyToPasteboard()
        } label: {
            if showsTitle {
                Text(L10n.s("Copy"))
                    .font(DroppyUI.font(.caption, .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, DroppyUI.Space.l)
                    .padding(.vertical, DroppyUI.Space.s)
                    .background(Color.white, in: Capsule())
            } else {
                Image(systemName: "doc.on.doc")
                    .font(DroppyUI.font(.caption, .bold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(Color.white, in: Circle())
                    .contentShape(Circle())
            }
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Copy screenshot"))
    }

    private func iconActionButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DroppyUI.font(.caption, .bold))
                .foregroundStyle(DroppyUI.text)
                .frame(width: 28, height: 28)
                .background(DroppyUI.cardRaised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }

    private func annotate() {
        guard let image = monitor.latestScreenshot?.image else { return }
        MarkupEditorWindowController.shared.show(
            image: image,
            suggestedName: monitor.latestScreenshot?.filename ?? "Screenshot"
        ) { annotated in
            let url = monitor.saveAnnotatedCopy(annotated)
            monitor.acceptAnnotation(annotated, url: url)
        }
    }

    private var textButtonTitle: String {
        if monitor.isExtractingText { return L10n.s("Reading…") }
        return monitor.latestScreenshot?.extractedText == nil ? L10n.s("Text") : L10n.s("Copied")
    }

    private func pillButton(_ title: String, accessibilityLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DroppyUI.font(.micro, .medium))
                .foregroundStyle(DroppyUI.text)
                .lineLimit(1)
                .padding(.horizontal, DroppyUI.Space.m)
                .padding(.vertical, DroppyUI.Space.s)
                .background(DroppyUI.cardRaised, in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

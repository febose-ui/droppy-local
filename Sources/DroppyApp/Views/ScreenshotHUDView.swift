import AppKit
import SwiftUI

public struct ScreenshotHUDView: View {
    @ObservedObject var monitor = ScreenshotMonitorService.shared

    public init() {}

    public var body: some View {
        HStack(spacing: 12) {
            // Thumbnail
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(hex: 0x1E1E22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    )

                if let img = monitor.latestScreenshot?.image {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 44, height: 44)

            // Text Info
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Screenshot"))
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Text(monitor.annotationNotice ?? monitor.latestScreenshot?.extractedText ?? monitor.latestScreenshot?.filename ?? L10n.s("Screenshot"))
                    .font(DroppyUI.font(9))
                    .foregroundStyle(monitor.annotationNotice == nil ? Color.white.opacity(0.5) : DroppyUI.mint)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Action Buttons: Text, Annotate, Pin, New capture, Copy, ✕
            HStack(spacing: 6) {
                pillButton(textButtonTitle) {
                    monitor.extractText()
                }
                .help(L10n.s("Recognise the text and copy it"))

                pillButton(L10n.s("Annotate")) {
                    guard let image = monitor.latestScreenshot?.image else { return }
                    MarkupEditorWindowController.shared.show(
                        image: image,
                        suggestedName: monitor.latestScreenshot?.filename ?? "Screenshot"
                    ) { annotated in
                        let url = monitor.saveAnnotatedCopy(annotated)
                        monitor.acceptAnnotation(annotated, url: url)
                    }
                }
                .help(L10n.s("Draw on the screenshot and save a copy"))

                pillButton(L10n.s("Pin")) {
                    monitor.pinScreenshot()
                }
                .help(L10n.s("Keep it pinned in Clipboard history"))

                // New captures: the area marquee and the window picker.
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
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.s("New capture"))
                .accessibilityLabel(L10n.s("New capture"))

                // Copy button (prominent white)
                Button {
                    monitor.copyToPasteboard()
                } label: {
                    Text(L10n.s("Copy"))
                        .font(DroppyUI.font(10, .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())

                // Close button
                Button {
                    monitor.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
            }
            // Buttons keep their natural width; the filename gives way
            // instead ("Copy" wrapped to "Co / py" in a narrow HUD).
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(hex: 0x0E0F12).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.6), radius: 16, y: 6)
        )
        .onHover { monitor.isHovered = $0 }
    }

    private var textButtonTitle: String {
        if monitor.isExtractingText { return L10n.s("Reading…") }
        return monitor.latestScreenshot?.extractedText == nil ? L10n.s("Text") : L10n.s("Copied")
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DroppyUI.font(9.5, .medium))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

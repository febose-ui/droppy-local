import SwiftUI
import UniformTypeIdentifiers

/// Text recognition for a dropped image or PDF, or a screen capture taken on
/// explicit request. Vision runs on this Mac; nothing is uploaded.
struct TextCaptureView: View {
    @ObservedObject private var service = TextCaptureDroplet.shared
    @State private var isTargeted = false

    private var permissionBinding: Binding<Bool> {
        Binding(
            get: { service.screenPermissionExplanation != nil },
            set: { if !$0 { service.screenPermissionExplanation = nil } }
        )
    }

    private var headerStatus: DropletStatus? {
        service.isWorking ? DropletStatus(L10n.s("Working"), tone: .active) : nil
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Element Capture"),
            symbol: "viewfinder",
            subtitle: L10n.s("Text from an image, PDF or the screen"),
            status: headerStatus,
            headerAction: DropletHeaderAction(
                symbol: "folder",
                label: L10n.s("Choose an image or PDF")
            ) {
                service.openFile()
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                DropletActionBar {
                    DropletActionButton(
                        title: L10n.s("Capture screen"),
                        symbol: "viewfinder",
                        role: .primary
                    ) {
                        service.explainScreenCapture()
                    }
                    DropletActionButton(
                        title: L10n.s("Copy text"),
                        symbol: "doc.on.doc",
                        isEnabled: !service.recognizedText.isEmpty
                    ) {
                        service.copyToClipboard()
                    }
                }

                dropZone

                HStack(spacing: 8) {
                    DropletStatusLine(
                        text: service.status,
                        tone: service.isWorking ? .active : .neutral
                    )
                    if service.isWorking {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(Text(L10n.s("Working")))
                    }
                }

                DropletFootnote(
                    text: L10n.s("Recognition uses Apple's on-device Vision framework. Dropping a file needs no permission; capturing a region or window asks for Screen Recording permission only when you request it.")
                )
            }
        }
        .alert(L10n.s("Screen Recording"), isPresented: permissionBinding) {
            Button(L10n.s("Allow and capture")) { service.requestScreenAccessAndCapture() }
            Button(L10n.s("Not now"), role: .cancel) {}
        } message: {
            Text(service.screenPermissionExplanation ?? "")
        }
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isTargeted ? DroppyUI.accent.opacity(0.07) : Color.white.opacity(0.03))
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isTargeted ? DroppyUI.accent.opacity(0.75) : Color.white.opacity(0.16),
                    style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                )

            if service.recognizedText.isEmpty {
                DropletMessage(
                    symbol: "text.viewfinder",
                    title: L10n.s("Drop an image or PDF here")
                )
                .padding(10)
            } else {
                ScrollView {
                    Text(service.recognizedText)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(DroppyUI.Space.m)
                }
            }
        }
        .frame(height: 176)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onDrop(of: [.image, .pdf], isTargeted: $isTargeted) { providers in
            service.acceptDrop(providers: providers)
            return true
        }
        .accessibilityElement(children: .contain)
    }
}

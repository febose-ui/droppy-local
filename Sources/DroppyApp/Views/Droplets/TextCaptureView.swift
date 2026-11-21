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

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Element Capture")).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                    Text(L10n.s("Text from an image, PDF or the screen"))
                        .font(DroppyUI.font(11)).foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: 8)
                Button { service.openFile() } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(DroppyUI.card, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Choose an image or PDF"))
            }

            HStack(spacing: DroppyUI.Space.s) {
                Button { service.explainScreenCapture() } label: {
                    Label(L10n.s("Capture screen"), systemImage: "viewfinder")
                        .font(DroppyUI.font(11, .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DroppyPressStyle())
                .frame(height: 30)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))

                Button { service.copyToClipboard() } label: {
                    Label(L10n.s("Copy text"), systemImage: "doc.on.doc")
                        .font(DroppyUI.font(11, .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DroppyPressStyle())
                .frame(height: 30)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .disabled(service.recognizedText.isEmpty)
            }
            .foregroundStyle(DroppyUI.text)

            dropZone

            HStack {
                Text(service.status)
                    .font(DroppyUI.font(10))
                    .foregroundStyle(service.isWorking ? DroppyUI.amber : DroppyUI.textTertiary)
                Spacer()
                if service.isWorking { ProgressView().controlSize(.small) }
            }

            Text(L10n.s("Recognition uses Apple's on-device Vision framework. Dropping a file needs no permission; a screen capture asks only when you request one. Coming later: drawing a marquee to pick a region — the public capture path here reads the whole display."))
                .font(DroppyUI.font(10))
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert(L10n.s("Screen Recording"), isPresented: permissionBinding) {
            Button(L10n.s("Allow and capture")) { service.requestScreenAccessAndCapture() }
            Button(L10n.s("Not now"), role: .cancel) {}
        } message: {
            Text(service.screenPermissionExplanation ?? "")
        }
    }

    private var dropZone: some View {
        ZStack {
            if service.recognizedText.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Text(L10n.s("Drop an image or PDF here"))
                        .font(DroppyUI.font(11.5, .semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(service.recognizedText)
                        .font(DroppyUI.font(11.5))
                        .foregroundStyle(DroppyUI.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
            }
        }
        .frame(height: 176)
        .notchSurface(tint: isTargeted ? DroppyUI.accent : nil, highlighted: isTargeted)
        .onDrop(of: [.image, .pdf], isTargeted: $isTargeted) { providers in
            service.acceptDrop(providers: providers)
            return true
        }
    }
}

import AVFoundation
import SwiftUI

/// The mirror transform, factored out so a test can verify the preview really
/// is flipped horizontally (scaleX −1) rather than just assumed.
enum CameraMirrorLayout {
    static var mirrorTransform: CGAffineTransform { CGAffineTransform(scaleX: -1, y: 1) }
}

struct CameraMirrorView: View {
    @ObservedObject var service: CameraMirrorService

    var body: some View {
        DropletHostView(title: L10n.s("Camera"), symbol: "video.fill",
                        subtitle: service.isRunning ? L10n.s("Live mirror · on this Mac only") : L10n.s("Built-in camera")) {
            if service.isRunning {
                CameraPreviewLayer(session: service.session)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash")
                        .font(DroppyUI.font(22))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Text(service.statusText.isEmpty
                         ? L10n.s("Turn Camera on to see a local mirror.")
                         : service.statusText)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 170)
            }
        }
    }
}

private struct CameraPreviewLayer: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        // A mirror reads like a mirror: the preview flips horizontally.
        layer.setAffineTransform(CameraMirrorLayout.mirrorTransform)
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let layer = nsView.layer?.sublayers?.first as? AVCaptureVideoPreviewLayer else { return }
        layer.frame = nsView.bounds
        layer.setAffineTransform(CameraMirrorLayout.mirrorTransform)
    }
}

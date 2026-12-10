import AVFoundation
import SwiftUI

/// The mirror transform, factored out so a test can verify the preview really
/// is flipped horizontally (scaleX −1) rather than just assumed.
enum CameraMirrorLayout {
    static var mirrorTransform: CGAffineTransform { CGAffineTransform(scaleX: -1, y: 1) }
}

struct CameraMirrorView: View {
    @ObservedObject var service: CameraMirrorService

    private var authorization: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    private var headerStatus: DropletStatus {
        if service.isRunning { return DropletStatus(L10n.s("Live"), tone: .active) }
        // "Turn Camera on…" is the benign not-yet-enabled instruction, not a
        // failure. Only an explicit denial/restriction or a real status error
        // gets the red tag.
        if authorization == .notDetermined { return DropletStatus(L10n.s("Off")) }
        return service.statusText.isEmpty
            ? DropletStatus(L10n.s("Off"))
            : DropletStatus(L10n.s("Error"), tone: .error)
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Camera"),
            symbol: "video.fill",
            subtitle: service.isRunning
                ? L10n.s("Live mirror · on this Mac only")
                : L10n.s("Built-in camera"),
            status: headerStatus
        ) {
            if service.isRunning {
                CameraPreviewLayer(session: service.session)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.white.opacity(0.08), lineWidth: 0.75)
                    }
                    .accessibilityHidden(true)
            } else {
                DropletMessage(
                    symbol: "video.slash",
                    title: service.statusText.isEmpty
                        ? L10n.s("Turn Camera on to see a local mirror.")
                        : service.statusText,
                    tone: service.statusText.isEmpty || authorization == .notDetermined ? .empty : .error
                )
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

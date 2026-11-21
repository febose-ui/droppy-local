import AVFoundation
import SwiftUI

struct CameraMirrorView: View {
    @ObservedObject var service: CameraMirrorService

    var body: some View {
        DropletHostView(title: "Camera", symbol: "video.fill",
                        subtitle: service.isRunning ? "Live mirror · on this Mac only" : "Built-in camera") {
            if service.isRunning {
                CameraPreviewLayer(session: service.session)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 22))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Text(service.statusText.isEmpty
                         ? "Turn Camera on to see a local mirror."
                         : service.statusText)
                        .font(DroppyUI.font(11))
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
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let layer = nsView.layer?.sublayers?.first as? AVCaptureVideoPreviewLayer else { return }
        layer.frame = nsView.bounds
    }
}

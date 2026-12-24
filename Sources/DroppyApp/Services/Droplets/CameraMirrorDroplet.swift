import AVFoundation
import Foundation

enum CameraPosition: String, Hashable, Sendable {
    case front, back, unspecified
}

/// A device-free description used by the picker and by tests. Real
/// AVCaptureDevice values are mapped into this before selection.
struct CameraCandidate: Equatable, Sendable {
    let uniqueID: String
    let isBuiltIn: Bool
    let position: CameraPosition
    let deviceType: String
}

enum CameraSelection {
    static func pick(_ candidates: [CameraCandidate]) -> CameraCandidate? {
        candidates.first { $0.isBuiltIn && $0.position == .front && $0.deviceType.contains("WideAngle") }
            ?? candidates.first { $0.isBuiltIn && $0.position == .front }
            ?? candidates.first { $0.isBuiltIn }
            ?? candidates.first
    }
}

@MainActor
final class CameraMirrorService: NSObject, ObservableObject, DropletStartable {
    static let shared = CameraMirrorService()

    @Published private(set) var isRunning = false
    @Published private(set) var statusText = ""

    let session = AVCaptureSession()
    let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        super.init()
        session.sessionPreset = .medium
    }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.cameraMirror) }

    func start() {
        refreshStatus()
        if isEnabled { startSession() }
    }

    func stop() {
        if session.isRunning {
            session.stopRunning()
        }
        clearInputs()
        isRunning = false
    }

    func settingsChanged() {
        refreshStatus()
        if isEnabled { startSession() } else { stop() }
    }

    private func refreshStatus() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: statusText = ""
        case .notDetermined: statusText = L10n.s("Turn on Camera when you enable this droplet.")
        case .denied: statusText = L10n.s("Camera is off for Droppy. Turn it on in System Settings.")
        case .restricted: statusText = L10n.s("Camera is restricted on this Mac.")
        @unknown default: statusText = L10n.s("No camera is available.")
        }
    }

    /// Call only from the owner's enable action.
    static func requestPermission(completion: @escaping (Bool) -> Void) {
        // AVFoundation answers on its own queue; the completion itself is
        // dereferenced only after this explicit main-actor hop.
        let completionBox = UncheckedSendableBox(completion)
        AVCaptureDevice.requestAccess(for: .video) { granted in
            onMain { completionBox.value(granted) }
        }
    }

    func candidates() -> [CameraCandidate] {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video, position: .unspecified).devices
        return devices.map {
            CameraCandidate(uniqueID: $0.uniqueID,
                            isBuiltIn: $0.deviceType == .builtInWideAngleCamera,
                            position: Self.position(of: $0),
                            deviceType: String(describing: $0.deviceType))
        }
    }

    private static func position(of device: AVCaptureDevice) -> CameraPosition {
        switch device.position {
        case .front: return .front
        case .back: return .back
        case .unspecified: return .front
        @unknown default: return .unspecified
        }
    }

    private func clearInputs() {
        guard !session.inputs.isEmpty else { return }
        session.beginConfiguration()
        for existing in session.inputs {
            session.removeInput(existing)
        }
        session.commitConfiguration()
    }

    private func startSession() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        guard !session.isRunning else { return }
        guard let chosen = CameraSelection.pick(candidates()),
              let device = AVCaptureDevice(uniqueID: chosen.uniqueID),
              let input = try? AVCaptureDeviceInput(device: device) else {
            statusText = L10n.s("No usable camera was found on this Mac.")
            return
        }
        session.beginConfiguration()
        for existing in session.inputs {
            session.removeInput(existing)
        }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            statusText = L10n.s("No usable camera was found on this Mac.")
            return
        }
        session.addInput(input)
        session.commitConfiguration()
        session.startRunning()
        isRunning = true
        statusText = ""
    }
}

import Foundation
import ServiceManagement

/// Manages the Launch at Login capability using modern SMAppService on macOS 13+.
/// Fails gracefully in test environments and non-bundled executions.
@MainActor
final class LaunchAtLoginService: ObservableObject {
    static let shared = LaunchAtLoginService()

    @Published private(set) var isEnabled: Bool = false

    var isSupported: Bool {
        guard !AppRuntime.isIsolated else { return false }
        guard Bundle.main.bundleIdentifier == AppIdentity.bundleID else { return false }
        return Bundle.main.bundleURL.pathExtension == "app"
    }

    init() {
        refresh()
    }

    func refresh() {
        guard isSupported else {
            isEnabled = false
            return
        }
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setEnabled(_ enable: Bool) {
        guard isSupported else {
            isEnabled = enable
            return
        }
        do {
            if enable {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            isEnabled = enable
        } catch {
            DroppyLog.redactedError(DroppyLog.launchAtLogin, "Launch at login change failed: \(error.localizedDescription)")
        }
    }
}

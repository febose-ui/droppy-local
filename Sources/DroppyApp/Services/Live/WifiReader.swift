import CoreLocation
import Foundation
import SystemConfiguration
import SystemConfiguration.CaptiveNetwork

/// What a Wi-Fi-name read can honestly report. No fabrication when Location
/// is denied and no network name is available.
enum WifiReadResult: Sendable {
    case name(String)
    case denied(missingUsageKey: Bool)
    case unavailable
}

/// Pure copy for the activity card, so the "Location access needed" wording
/// is testable without a CLLocationManager.
enum WifiNameCopy {
    static func detail(for result: WifiReadResult) -> String? {
        switch result {
        case .name(let ssid): return "Connected · \(ssid)"
        case .denied: return "Location access needed"
        case .unavailable: return nil
        }
    }

    static func needsSettingsAction(_ result: WifiReadResult) -> Bool {
        if case .denied = result { return true }
        return false
    }
}

// `CNCopyCurrentNetworkInfo` is `API_UNAVAILABLE(macos)` in the SDK headers,
// but the public C symbol ships in the macOS SystemConfiguration framework
// (it is in the SDK's .tbd). Declaring it by symbol keeps this build on public
// API with no new linker entry. The SSID dictionary key is the documented
// literal "SSID"; the kCNNetworkInfoKeySSID constant is likewise unavailable
// on macOS. `CNCopySupportedInterfaces` itself is available on macOS 10.8+.
@_silgen_name("CNCopyCurrentNetworkInfo")
private func copyCurrentNetworkInfo(_ interfaceName: CFString) -> Unmanaged<CFDictionary>?

private enum CaptiveNetworkReader {
    static func currentSSID() -> String? {
        guard let interfaces = CNCopySupportedInterfaces() as? [String] else { return nil }
        for name in interfaces {
            guard let info = copyCurrentNetworkInfo(name as CFString)?.takeRetainedValue() as? [String: Any] else { continue }
            if let ssid = info["SSID"] as? String, !ssid.isEmpty { return ssid }
        }
        return nil
    }
}

/// Reads the current SSID only after the user switches the activity on. The
/// Location prompt is requested from `userDidEnable()` (a Settings action),
/// never from `start()`. Off when its key is off; the read itself is off-main
/// and the cached name is owned by the caller.
///
/// The Location prompt needs `NSLocationWhenInUseUsageDescription` in
/// Info.plist (outside this lane). Without the usage string the code refuses
/// to request and posts the honest denied card rather than crashing.
@MainActor
final class WifiReader: NSObject, CLLocationManagerDelegate {
    static let shared = WifiReader()

    private var manager: CLLocationManager?
    private static let usageKey = "NSLocationWhenInUseUsageDescription"

    func userDidEnable() {
        guard !AppRuntime.isIsolated else { return }
        guard Self.currentAuthorization() == .notDetermined else { return }
        guard Bundle.main.object(forInfoDictionaryKey: Self.usageKey) != nil else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        manager.requestWhenInUseAuthorization()
        self.manager = manager
    }

    /// Completion is delivered on the main actor. The read runs on a utility
    /// queue and never polls on its own; `LiveActivityCenter` owns the cadence.
    func read(completion: @escaping @Sendable (WifiReadResult) -> Void) {
        onMain {
            let status = Self.currentAuthorization()
            guard Self.authorized(status) else {
                let missing = Bundle.main.object(forInfoDictionaryKey: Self.usageKey) == nil
                completion(.denied(missingUsageKey: missing))
                return
            }
            DispatchQueue.global(qos: .utility).async {
                let ssid = CaptiveNetworkReader.currentSSID()
                onMain { completion(ssid.map(WifiReadResult.name) ?? .unavailable) }
            }
        }
    }

    nonisolated static func authorized(_ status: CLAuthorizationStatus) -> Bool {
        // macOS exposes `.authorized` (when-in-use) and `.authorizedAlways`;
        // `.authorizedWhenInUse` is an iOS-only spelling in this SDK.
        status == .authorized || status == .authorizedAlways
    }

    nonisolated private static func currentAuthorization() -> CLAuthorizationStatus {
        CLLocationManager().authorizationStatus
    }
}

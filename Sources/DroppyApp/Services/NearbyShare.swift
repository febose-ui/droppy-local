import AppKit
import Foundation

/// The honest part of the LocalSend droplet: nearby file sharing with Apple's
/// public AirDrop sharing service. This is NOT the LocalSend peer protocol —
/// nothing is invented about that. No account, no server, no new permission.
enum NearbyShare {
    static func service(for urls: [URL]) -> NSSharingService? {
        guard !urls.isEmpty else { return nil }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return nil }
        return service
    }

    static func canShare(_ urls: [URL]) -> Bool { service(for: urls) != nil }

    @discardableResult
    static func share(_ urls: [URL]) -> Bool {
        guard let service = service(for: urls) else { return false }
        service.perform(withItems: urls)
        return true
    }
}

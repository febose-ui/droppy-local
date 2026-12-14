import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Memoizes whether AirDrop is available on this Mac for passive `clipMenu`
/// construction (evaluated at most once per Clips mount, only if a file/image
/// clip renders, without passing unverified URLs) and bridges the point-of-use
/// `NearbyShare.share` handoff so tests can inject deterministic refusal/retry.
@MainActor
final class ClipNearbyCapability {
    private let check: @MainActor () -> Bool
    private let performShare: @MainActor ([URL]) -> Bool
    private var cached: Bool?

    init(
        check: @escaping @MainActor () -> Bool = { NearbyShare.isAvailable },
        perform: @escaping @MainActor ([URL]) -> Bool = { NearbyShare.share($0) }
    ) {
        self.check = check
        self.performShare = perform
    }

    var isAvailable: Bool {
        if let cached { return cached }
        let value = check()
        cached = value
        return value
    }

    func share(_ urls: [URL]) -> Bool {
        performShare(urls)
    }
}

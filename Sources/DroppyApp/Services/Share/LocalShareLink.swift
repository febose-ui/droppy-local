import Foundation

/// Presentation facts for Droppy's local-only share link. The pasteboard carries
/// the archive as a file URL plus the same `file://` URL as text; both are useful
/// on this Mac only and have no server-side expiry because there is no server.
enum LocalShareLink {
    static func urlString(for archive: URL) -> String { archive.absoluteString }

    static var limitsSummary: String {
        L10n.f("Up to %lld items · %@", ShareLimits.maximumItems, ShareSize.formatted(ShareLimits.maximumTotalBytes, hasUnknown: false))
    }

    static var expirySummary: String { L10n.s("Local only · this Mac · no expiry") }
}

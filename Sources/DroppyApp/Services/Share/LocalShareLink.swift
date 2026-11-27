import Foundation

/// Presentation facts for Droppy's local-only share link. The link is the
/// archive's file URL copied as text; it is useful on this Mac only and has no
/// server-side expiry because there is no server.
enum LocalShareLink {
    static func urlString(for archive: URL) -> String { archive.absoluteString }

    static var limitsSummary: String {
        L10n.f("Up to %lld items · %@", ShareLimits.maximumItems, ShareSize.formatted(ShareLimits.maximumTotalBytes, hasUnknown: false))
    }

    static var expirySummary: String { L10n.s("Local only · this Mac · no expiry") }
}

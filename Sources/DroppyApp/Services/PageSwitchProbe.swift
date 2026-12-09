import Foundation

/// Gate and target parsing for the scripted island page-switch probe. Unlike
/// the open probe this route is review-only: a real launch never enables it,
/// even if the environment variables are present.
enum PageSwitchProbe {
    /// Darwin notify name posted by the tiny open-latency helper. The helper
    /// only carries the notification; the destination travels through a file in
    /// the isolated review root so arbitrary notification senders cannot inject
    /// anything beyond one allowlisted tab raw value.
    static let notificationName = "droppy.probePageSwitch"
    static let targetFileName = "page-switch-target"

    static func targetURL(root: URL) -> URL {
        root.appendingPathComponent(targetFileName, isDirectory: false)
    }

    /// All three gates are intentional: an isolated review root, the probe flag
    /// and the isolated confirmation. A validation log is also required because
    /// the probe has no useful output without one. Thus ordinary launches,
    /// ordinary isolated renders and even partially configured review launches
    /// all fail closed.
    static func isEnabled(isolated: Bool, environment: [String: String]) -> Bool {
        guard isolated,
              environment["DROPPY_PAGE_PROBE"] == "1",
              environment["DROPPY_PAGE_PROBE_ISOLATED"] == "1",
              let log = environment["DROPPY_VALIDATION_LOG"], !log.isEmpty
        else { return false }
        return true
    }

    /// The file contents are untrusted input. Whitespace is tolerated because
    /// shell writes often append a newline; anything outside `Tab`'s fixed raw
    /// values is ignored rather than coerced into a lookup or path.
    static func target(from contents: String) -> NotchHUDView.Tab? {
        NotchHUDView.Tab(rawValue: contents.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func target(in root: URL) -> NotchHUDView.Tab? {
        guard let data = try? Data(contentsOf: targetURL(root: root)),
              let contents = String(data: data, encoding: .utf8),
              data.count < 128 else { return nil }
        return target(from: contents)
    }
}

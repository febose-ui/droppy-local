import AppKit
import Foundation

/// Recognises links to video meetings so the island can offer an explicit
/// Join action. Detection is pure and never opens anything: `join(_:)` is
/// called only from a button or menu item the person clicked.
enum MeetingLinks {
    private static let providers: [(host: String, name: String)] = [
        ("zoom.us", "Zoom"),
        ("meet.google.com", "Google Meet"),
        ("teams.microsoft.com", "Microsoft Teams"),
        ("teams.live.com", "Microsoft Teams"),
        ("webex.com", "Webex"),
    ]

    /// "Zoom", "Google Meet", … for a recognised link, otherwise nil.
    static func provider(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return nil }
        for entry in providers where host == entry.host || host.hasSuffix("." + entry.host) {
            return entry.name
        }
        return nil
    }

    static func isMeeting(_ url: URL) -> Bool { provider(for: url) != nil }

    /// A meeting link on its own or inside pasted invite text. Trailing
    /// punctuation is trimmed so "Join https://zoom.us/j/123." still works.
    static func meetingURL(in text: String) -> URL? {
        let punctuation = CharacterSet(charactersIn: "<>\"'.,;:)]}")
        for word in text.split(whereSeparator: \.isWhitespace) {
            let trimmed = String(word).trimmingCharacters(in: punctuation)
            guard let url = URL(string: trimmed), isMeeting(url) else { continue }
            return url
        }
        return nil
    }

    /// The only place a meeting is opened, reached by an explicit click.
    static func join(_ url: URL) {
        guard isMeeting(url) else { return }
        NSWorkspace.shared.open(url)
    }
}

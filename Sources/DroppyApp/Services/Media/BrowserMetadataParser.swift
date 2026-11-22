import AppKit
import CoreServices
import Foundation

/// Everything needed to turn a browser's front-tab title/URL into honest
/// playback metadata lives here as pure code: the site allowlist, title
/// parsing, the AppleScript text, and the Automation-consent copy. Nothing in
/// this file reads a browser — `BrowserNowPlaying` does that, and only after
/// the feature is switched on.
///
/// Only Safari and Chromium-family browsers are supported. Chromium browsers
/// expose `title`/`URL of active tab of front window`; Safari exposes
/// `name`/`URL of front document`. Both are public scripting dictionary
/// properties — no `do JavaScript`, no injected script, no private framework.
/// Firefox and everything else are deliberately absent: they do not expose a
/// front-tab title/URL through Apple Events, so we would have to guess.
enum BrowserMetadataParser {
    // MARK: - Sites

    struct Site: Equatable, Sendable {
        let host: String
        let label: String
        /// Browser tab titles append one of these after a dash or a pipe.
        let tabSuffixes: [String]
    }

    /// A deliberately tiny allowlist. Each entry is a host whose tab title is
    /// a song description we can parse with a documented convention; unknown
    /// hosts return nil rather than inventing an artist.
    static let sites: [Site] = [
        Site(host: "music.youtube.com", label: "YouTube Music", tabSuffixes: ["YouTube Music", "YouTube"]),
        Site(host: "www.youtube.com", label: "YouTube", tabSuffixes: ["YouTube"]),
        Site(host: "youtube.com", label: "YouTube", tabSuffixes: ["YouTube"]),
        Site(host: "m.youtube.com", label: "YouTube", tabSuffixes: ["YouTube"]),
        Site(host: "youtu.be", label: "YouTube", tabSuffixes: ["YouTube"]),
    ]

    static func site(for urlString: String) -> Site? {
        guard let url = URL(string: urlString),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased() else { return nil }
        return sites.first { $0.host == host }
    }

    // MARK: - Parsed metadata

    enum Confidence: String, Sendable {
        /// `Song · Artist` — YouTube Music's own separator, unambiguous.
        case high
        /// `Artist - Title` — a long-standing upload convention, but the same
        /// sign is used the other way round often enough to qualify the result.
        case medium
    }

    struct Track: Equatable, Sendable {
        let title: String
        let artist: String
        let site: String
        let confidence: Confidence
    }

    struct TabInfo: Equatable, Sendable {
        let title: String
        let url: String
    }

    struct Candidate: Equatable, Sendable {
        /// Browser display name, used as `NowPlayingService.source`.
        let source: String
        let bundleID: String
        let title: String
        let artist: String
        let site: String
        let confidence: Confidence
    }

    /// How certain we are, shown next to the title so a guessed split is never
    /// passed off as a verified metadata read.
    static func detail(for candidate: Candidate) -> String {
        let level = candidate.confidence == .high ? "clear split" : "best guess"
        return "\(candidate.site) tab · from the tab title · \(level)"
    }

    // MARK: - AppleScript

    /// The raw `title|||url` reply. `MediaScriptRunner` wraps the script in its
    /// own error envelope, which never reaches here as a tab.
    static func parseTabOutput(_ output: String?) -> TabInfo? {
        guard let output, !output.isEmpty,
              !output.hasPrefix(MediaScriptRunner.errorPrefix) else { return nil }
        let parts = output.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let url = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !url.isEmpty else { return nil }
        return TabInfo(title: title, url: url)
    }

    static func script(for browser: BrowserTarget) -> String {
        switch browser.kind {
        case .safari:
            return """
            tell application "\(browser.scriptName)"
                if (count of documents) is 0 then return ""
                set t to name of front document
                set u to URL of front document
                return t & "|||" & u
            end tell
            """
        case .chromium:
            return """
            tell application "\(browser.scriptName)"
                if (count of windows) is 0 then return ""
                set t to title of active tab of front window
                set u to URL of active tab of front window
                return t & "|||" & u
            end tell
            """
        }
    }

    // MARK: - Title parsing

    private static let dotSeparators = [" \u{00B7} ", "\u{00B7}", " \u{2022} "]
    private static let dashSeparators = [" - ", " \u{2013} ", " \u{2014} "]

    /// Words that make a bracketed tail an annotation rather than part of the
    /// song (e.g. "(Official Music Video)"). "(feat. Drake)" is kept whole.
    private static let annotationWords: Set<String> = [
        "official", "music", "video", "audio", "lyric", "lyrics", "hd", "hq",
        "4k", "8k", "1080p", "720p", "live", "visualizer", "visualiser", "version",
    ]

    private struct Split {
        let left: String
        let right: String
        let at: Int
    }

    static func parse(title rawTitle: String, url urlString: String) -> Track? {
        guard let site = site(for: urlString) else { return nil }
        var text = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // "Artist - Song (Official Video) - YouTube" -> drop the browser suffix.
        for suffix in site.tabSuffixes {
            for joiner in [" - ", " | ", " \u{2014} "] {
                let token = joiner + suffix
                if text.count > token.count, text.lowercased().hasSuffix(token.lowercased()) {
                    text = String(text.dropLast(token.count))
                    break
                }
            }
        }
        text = tidy(stripAnnotations(text))

        let dot = firstSplit(text, separators: dotSeparators)
        let dash = firstSplit(text, separators: dashSeparators)

        let title: String
        let artist: String
        let confidence: Confidence
        if let dot {
            // YouTube Music writes "Song · Artist".
            title = dot.left
            artist = dot.right
            confidence = .high
        } else if let dash {
            // The long-standing upload form is "Artist - Title". It is also
            // used backwards often enough that we only claim medium confidence.
            artist = dash.left
            title = dash.right
            confidence = .medium
        } else {
            return nil
        }

        guard valid(title), valid(artist) else { return nil }
        return Track(title: title, artist: artist, site: site.label, confidence: confidence)
    }

    /// Builds a candidate only when both sides of a known convention were found.
    static func candidate(from info: TabInfo, browser: BrowserTarget) -> Candidate? {
        guard let track = parse(title: info.title, url: info.url) else { return nil }
        return Candidate(source: browser.displayName, bundleID: browser.bundleID,
                         title: track.title, artist: track.artist,
                         site: track.site, confidence: track.confidence)
    }

    private static func valid(_ part: String) -> Bool {
        let text = tidy(part)
        guard !text.isEmpty, text.count <= 120 else { return false }
        let generic: Set<String> = ["youtube", "youtube music", "official video",
                                    "official audio", "lyrics", "home", "music"]
        return !generic.contains(text.lowercased())
    }

    private static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstSplit(_ text: String, separators: [String]) -> Split? {
        var best: Split?
        for separator in separators {
            guard let range = text.range(of: separator) else { continue }
            let left = tidy(String(text[..<range.lowerBound]))
            let right = tidy(String(text[range.upperBound...]))
            guard !left.isEmpty, !right.isEmpty else { continue }
            let at = text.distance(from: text.startIndex, to: range.lowerBound)
            if let current = best, current.at <= at { continue }
            best = Split(left: left, right: right, at: at)
        }
        return best
    }

    private static func stripAnnotations(_ text: String) -> String {
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "(" || character == "[",
               let end = text[index...].firstIndex(of: character == "(" ? ")" : "]"),
               isAnnotation(String(text[text.index(after: index)..<end])) {
                index = text.index(after: end)
                continue
            }
            out.append(character)
            index = text.index(after: index)
        }
        return out
    }

    private static func isAnnotation(_ inner: String) -> Bool {
        let words = inner.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !words.isEmpty else { return false }
        return words.allSatisfy { annotationWords.contains(String($0)) }
    }
}

// MARK: - Browser registry

struct BrowserTarget: Hashable, Sendable {
    enum Kind: String, Sendable {
        case safari
        case chromium
    }

    let kind: Kind
    /// Short name shown in Settings and as `NowPlayingService.source`.
    let displayName: String
    /// Name AppleScript uses in `tell application "…"`.
    let scriptName: String
    let bundleID: String
}

enum BrowserRegistry {
    static let safari = BrowserTarget(kind: .safari, displayName: "Safari",
                                      scriptName: "Safari", bundleID: "com.apple.Safari")
    static let brave = BrowserTarget(kind: .chromium, displayName: "Brave",
                                     scriptName: "Brave Browser", bundleID: "com.brave.Browser")
    static let chrome = BrowserTarget(kind: .chromium, displayName: "Chrome",
                                      scriptName: "Google Chrome", bundleID: "com.google.Chrome")
    static let edge = BrowserTarget(kind: .chromium, displayName: "Edge",
                                    scriptName: "Microsoft Edge", bundleID: "com.microsoft.edgemac")
    static let vivaldi = BrowserTarget(kind: .chromium, displayName: "Vivaldi",
                                       scriptName: "Vivaldi", bundleID: "com.vivaldi.Vivaldi")

    /// Firefox (`org.mozilla.firefox`) and all other browsers are intentionally
    /// not listed: there is no public front-tab Apple Events dictionary.
    static let all: [BrowserTarget] = [safari, brave, chrome, edge, vivaldi]

    static func target(forBundleID bundleID: String?) -> BrowserTarget? {
        guard let bundleID else { return nil }
        return all.first { $0.bundleID == bundleID }
    }

    static func target(forDisplayName name: String) -> BrowserTarget? {
        all.first { $0.displayName == name }
    }

    /// Read-only Launch Services lookup; never launches an app.
    static func installed() -> [BrowserTarget] {
        all.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }
}

// MARK: - Automation consent (introspection only)

enum BrowserAutomationStatus: String, Sendable {
    case authorized
    case notDetermined
    case denied
    case unknown
}

enum BrowserAutomationCopy {
    static func detail(for status: BrowserAutomationStatus, browser: String) -> String {
        switch status {
        case .authorized:
            return "Automation allowed · Droppy can read \(browser)'s front tab"
        case .notDetermined:
            return "Automation not set · Droppy hasn't asked. Allow it in System Settings if you want tab titles."
        case .denied:
            return "Automation denied · open System Settings to let Droppy read \(browser)'s front tab"
        case .unknown:
            return "Automation state unavailable · check in System Settings"
        }
    }

    static func needsSettingsAction(_ status: BrowserAutomationStatus) -> Bool {
        status != .authorized
    }

    static let footnote = "Reading a tab title needs Automation consent for each browser. Droppy never asks on its own — Open only shows the System Settings controls. Firefox and other browsers aren't supported."
}

enum BrowserAutomation {
    /// `AEDeterminePermissionToAutomateTarget` with `askIfNeeded = false`:
    /// this only reports the state and can never show a consent prompt.
    static func status(for browser: BrowserTarget) -> BrowserAutomationStatus {
        guard !AppRuntime.isIsolated else { return .unknown }
        let target = NSAppleEventDescriptor(bundleIdentifier: browser.bundleID)
        let wildCard: OSType = 0x2A2A2A2A // '****'
        let code = AEDeterminePermissionToAutomateTarget(target.aeDesc, wildCard, wildCard, false)
        switch code {
        case 0: return .authorized
        case -1743: return .notDetermined // errAEWaitPermToSet
        case -1744: return .denied        // errAEEventNotPermitted
        default: return .unknown
        }
    }
}

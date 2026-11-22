import Foundation

/// Honest, pure capability notes for media features this local build either
/// cannot drive or can only approximate. Every string here is the exact text
/// shown to the user, so tests assert them: a future edit must not quietly
/// claim more than the app actually does.
///
/// No private framework is used. MediaRemote (the only way a native app can
/// read another app's actual Now Playing state, including Media Key playback
/// in a browser) is private, and Spotify's real upcoming queue needs its
/// public Web API with a user account. Browser tab titles are read instead as
/// an explicit best-effort source; we say so rather than faking a track or a
/// queue.
enum MediaSourceSupport {
    struct Capability: Equatable, Sendable {
        let source: String
        let title: String
        let detail: String
    }

    /// Shown on the Kaset YouTube Music droplet, which is not in this build.
    /// Browser playback itself is now a real, opt-in best-effort source (see
    /// `BrowserNowPlaying`), so the reason is no longer "no public API".
    static var youTubeMusicNote: String {
        L10n.s("Coming later \u{2014} this droplet isn't in this build. Browser playback is best effort: a music tab's title in Safari or Brave when you turn it on.")
    }
    /// Shown for Spotify's Playing Next. Exact text.
    static var spotifyQueueDetail: String { L10n.s("A real Spotify queue needs Spotify's public Web API, which requires an account. This local build is account-free, so Playing Next shows the current playlist's following tracks instead.") }
    /// Fallback for any other player whose queue we cannot read.
    static var genericQueueDetail: String { L10n.s("This player does not share its upcoming tracks with other apps, so there is no queue to show.") }
    /// Why a shuffled playlist is not a queue.
    static var shuffleDetail: String { L10n.s("Shuffle picks the next track at random, so the playlist order below is not what will play.") }

    /// The capability card for browser playback, used by callers that need a
    /// title as well as the note. Nothing here starts or reads a browser.
    static var youTubeMusic: Capability { Capability(
        source: L10n.s("YouTube Music"),
        title: L10n.s("Coming later"),
        detail: youTubeMusicNote
    ) }

    /// `nil` means the source is one this app really reads (Music / Spotify).
    /// A browser source gets the honest "Coming later" note, never a track.
    static func note(forSource source: String) -> String? {
        switch source.lowercased() {
        case "youtube music", "youtube music in a browser", "com.google.youtube-music", "youtubemusic":
            return youTubeMusicNote
        default:
            return nil
        }
    }

    /// Why a true upcoming queue is unavailable for a source that is playing.
    /// Spotify gets the Web-API explanation; other unreadable sources get the
    /// generic one. The short user-facing label ("doesn't share what's next")
    /// is kept separately by NowPlayingService so its existing wording is not
    /// changed underneath saved snapshots.
    static func queueDetail(forSource source: String) -> String {
        source == "Spotify" ? spotifyQueueDetail : genericQueueDetail
    }
}

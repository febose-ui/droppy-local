import Combine
import Foundation

/// The Lyrics droplet: time-synced lines for the playing song, fetched from
/// lrclib.net (a free public lyrics database, no account). Off until switched
/// on in the Droplet Store, because turning it on sends the song title,
/// artist and length to that site. Nothing else is sent.
///
/// Fetched lyrics are also kept in a small on-disk cache so the same song does
/// not need a second network round trip. If lrclib only has plain (unsynced)
/// lyrics, those lines are spread evenly over the track and marked "Unsynced"
/// rather than being passed off as timed lines.
@MainActor
final class LyricsService: ObservableObject {
    static let shared = LyricsService()
    nonisolated static let enabledKey = "settings.droplet.lyrics"
    /// Raw key (on by default) to disable the on-disk lyrics cache.
    nonisolated static let cacheEnabledKey = "settings.media.lyrics.cache"

    struct Line: Equatable, Sendable {
        let time: TimeInterval
        let text: String
        /// True when the time was estimated from a plain lyric's position.
        var approximate = false
    }

    /// The two raw strings the public API returns. Keeping both lets a plain-
    /// only result still be shown, with an honest timing label.
    struct Fetched: Equatable, Sendable {
        let synced: String?
        let plain: String?
    }

    /// The tag shown next to estimated lines.
    nonisolated static let unsyncedLabel = "Unsynced"

    @Published private(set) var lines: [Line] = []
    @Published private(set) var trackKey: String?
    /// True when the current lines came from plain lyrics spread over the track.
    @Published private(set) var isApproximate = false

    private var observer: AnyCancellable?
    private var task: Task<Void, Never>?
    /// Lines and in-flight raw fetches already seen this session, bounded like
    /// the on-disk cache so a long listening session cannot grow without limit.
    private var memoryCache = LyricsMemoryCache()
    private let cacheDirectory: URL
    private let defaults: UserDefaults

    init(cacheDirectory: URL = LyricsCacheStore.defaultDirectory(), defaults: UserDefaults = .droppy) {
        self.cacheDirectory = cacheDirectory
        self.defaults = defaults
    }

    nonisolated static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }
    nonisolated static var isCacheEnabled: Bool { cacheEnabled(in: .droppy) }
    /// Pure read so tests can inject a throwaway defaults domain.
    nonisolated static func cacheEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: cacheEnabledKey) as? Bool ?? true
    }
    private var cacheEnabled: Bool { Self.cacheEnabled(in: defaults) }

    /// Follows the player while the droplet is on.
    func start(player: NowPlayingService? = nil) {
        guard observer == nil else { return }
        let player = player ?? .shared
        observer = player.$trackName.combineLatest(player.$artistName, player.$source)
            .removeDuplicates { $0 == $1 }
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self, weak player] track, artist, source in
                guard let self, let player else { return }
                self.trackChanged(track: track, artist: artist, duration: player.duration, hasSource: source != nil)
            }
    }

    /// The droplet was switched on or off: fetch for the current song, or clear.
    func settingsChanged(player: NowPlayingService? = nil) {
        let player = player ?? .shared
        let enabled = Self.isEnabled
        guard enabled != wasEnabled else { return }
        wasEnabled = enabled
        memoryCache.removeAll()
        trackChanged(track: player.trackName, artist: player.artistName, duration: player.duration, hasSource: player.source != nil)
    }

    private var wasEnabled = LyricsService.isEnabled

    private func trackChanged(track: String, artist: String, duration: TimeInterval, hasSource: Bool) {
        task?.cancel()
        let key = "\(artist)\u{1F}\(track)"
        trackKey = key
        guard Self.isEnabled, hasSource else {
            lines = []
            isApproximate = false
            return
        }
        if let cached = memoryCache.entry(for: key), let builtLines = cached.lines {
            lines = builtLines
            isApproximate = cached.approximate
            return
        }
        lines = []
        isApproximate = false
        task = Task { [weak self] in
            guard let self else { return }
            // Disk before network: a previously heard song should not need a
            // second request. All file IO happens on a detached task.
            var fetched = self.memoryCache.entry(for: key)?.raw
            if fetched == nil, self.cacheEnabled,
               let entry = await LyricsCacheStore.loadAsync(
                   key: LyricsCacheStore.key(track: track, artist: artist),
                   directory: self.cacheDirectory
               ) {
                fetched = Fetched(synced: entry.syncedLyrics, plain: entry.plainLyrics)
            }
            var fromNetwork = false
            if fetched == nil {
                fetched = await Self.fetch(track: track, artist: artist, duration: duration)
                fromNetwork = true
            }
            guard !Task.isCancelled, self.trackKey == key else { return }
            if let fetched { self.memoryCache.storeRaw(fetched, for: key) }
            if fromNetwork, self.cacheEnabled, let fetched {
                let entry = LyricsCacheEntry(track: track, artist: artist,
                                             syncedLyrics: fetched.synced,
                                             plainLyrics: fetched.plain,
                                             savedAt: Date())
                await LyricsCacheStore.saveAsync(entry,
                                                 key: LyricsCacheStore.key(track: track, artist: artist),
                                                 directory: self.cacheDirectory,
                                                 limit: LyricsCacheStore.defaultLimit)
                guard !Task.isCancelled, self.trackKey == key else { return }
            }
            let built = Self.buildLines(fetched, duration: duration)
            self.memoryCache.storeLines(built.0, approximate: built.1, for: key)
            self.lines = built.0
            self.isApproximate = built.1
        }
    }

    /// The line being sung at `elapsed`, or nil before the first one.
    func line(at elapsed: TimeInterval) -> String? {
        Self.line(in: lines, at: elapsed)
    }

    nonisolated static func line(in lines: [Line], at elapsed: TimeInterval) -> String? {
        guard let index = lines.lastIndex(where: { $0.time <= elapsed }) else { return nil }
        let text = lines[index].text
        return text.isEmpty ? nil : text
    }

    // MARK: - Pure line building

    /// Synced lines when lrclib has them; otherwise plain lines spread over
    /// the track and flagged approximate. The second value is the honesty flag.
    nonisolated static func buildLines(_ fetched: Fetched?, duration: TimeInterval) -> ([Line], Bool) {
        guard let fetched else { return ([], false) }
        if let synced = fetched.synced, !synced.isEmpty {
            let timed = parseLRC(synced)
            if !timed.isEmpty { return (timed, false) }
        }
        if let plain = fetched.plain, !plain.isEmpty {
            return (distribute(parsePlain(plain), duration: duration), true)
        }
        return ([], false)
    }

    /// Plain lyric text is one line per newline; blank lines are instrumental
    /// gaps and are dropped.
    nonisolated static func parsePlain(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Spread plain lines evenly across a track. Every returned time is within
    /// `[0, duration)`; with no usable duration there is nothing honest to say,
    /// so no lines are invented.
    nonisolated static func distribute(_ texts: [String], duration: TimeInterval) -> [Line] {
        guard duration.isFinite, duration > 0, !texts.isEmpty else { return [] }
        let count = texts.count
        return texts.enumerated().map { index, text in
            Line(time: duration * Double(index) / Double(count), text: text, approximate: true)
        }
    }

    nonisolated private static let maxLRCPayloadBytes = 512 * 1024
    nonisolated private static let maxResponseBytes = 2 * 1024 * 1024
    nonisolated private static let maxTrackDuration: TimeInterval = 86_400 * 7

    /// `[mm:ss.xx] words` lines, any number of time tags per line, sorted.
    nonisolated static func parseLRC(_ text: String) -> [Line] {
        guard text.utf8.count <= maxLRCPayloadBytes else { return [] }
        var result: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
                if parts.count == 2, let minutes = Int(parts[0]), minutes >= 0, minutes < 10_000,
                   let seconds = Double(parts[1]), seconds.isFinite, seconds >= 0, seconds < 60 {
                    times.append(Double(minutes) * 60 + seconds)
                }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            result += times.map { Line(time: $0, text: words) }
        }
        return result.sorted { $0.time < $1.time }
    }

    nonisolated private static func fetch(track: String, artist: String, duration: TimeInterval) async -> Fetched? {
        guard var components = URLComponents(string: "https://lrclib.net/api/get") else { return nil }
        let safeDuration = (duration.isFinite && duration > 0 && duration < maxTrackDuration)
            ? [URLQueryItem(name: "duration", value: String(Int(duration.rounded())))]
            : []
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist),
        ] + safeDuration
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Droppy Local", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= maxResponseBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let synced = object["syncedLyrics"] as? String
        let plain = object["plainLyrics"] as? String
        guard (synced?.isEmpty == false) || (plain?.isEmpty == false) else { return nil }
        return Fetched(synced: synced, plain: plain)
    }
}

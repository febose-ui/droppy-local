import Combine
import Foundation

/// The Lyrics droplet: time-synced lines for the playing song, fetched from
/// lrclib.net (a free public lyrics database, no account). Off until switched
/// on in the Droplet Store, because turning it on sends the song title,
/// artist and length to that site. Nothing else is sent.
@MainActor
final class LyricsService: ObservableObject {
    static let shared = LyricsService()
    nonisolated static let enabledKey = "settings.droplet.lyrics"

    struct Line: Equatable, Sendable {
        let time: TimeInterval
        let text: String
    }

    @Published private(set) var lines: [Line] = []
    @Published private(set) var trackKey: String?

    private var observer: AnyCancellable?
    private var task: Task<Void, Never>?
    private var cache: [String: [Line]] = [:]

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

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
        cache.removeAll()
        trackChanged(track: player.trackName, artist: player.artistName, duration: player.duration, hasSource: player.source != nil)
    }

    private var wasEnabled = LyricsService.isEnabled

    private func trackChanged(track: String, artist: String, duration: TimeInterval, hasSource: Bool) {
        task?.cancel()
        let key = "\(artist)\u{1F}\(track)"
        trackKey = key
        guard Self.isEnabled, hasSource else {
            lines = []
            return
        }
        if let cached = cache[key] {
            lines = cached
            return
        }
        lines = []
        task = Task { [weak self] in
            let fetched = await Self.fetch(track: track, artist: artist, duration: duration)
            guard !Task.isCancelled, let self, self.trackKey == key else { return }
            self.cache[key] = fetched
            self.lines = fetched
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

    /// `[mm:ss.xx] words` lines, any number of time tags per line, sorted.
    nonisolated static func parseLRC(_ text: String) -> [Line] {
        var result: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
                if parts.count == 2, let minutes = Int(parts[0]), minutes >= 0,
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

    nonisolated private static func fetch(track: String, artist: String, duration: TimeInterval) async -> [Line] {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist),
        ] + (duration > 0 ? [URLQueryItem(name: "duration", value: String(Int(duration.rounded())))] : [])
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Droppy Local", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let synced = object["syncedLyrics"] as? String else { return [] }
        return parseLRC(synced)
    }
}

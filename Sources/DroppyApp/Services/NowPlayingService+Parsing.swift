import Foundation

/// Pure parsing for the osascript wire formats, separated from the service so
/// fixture tests exercise every branch without a player, a process or the
/// main actor. Everything here is a static pure function of its input.
extension NowPlayingService {
    /// One track readout as the players report it. Durations are raw — the
    /// caller applies the Spotify milliseconds conversion, because that is a
    /// per-source convention rather than a wire-format fact.
    struct TrackReadout: Equatable {
        let name: String
        let artist: String
        let state: String
        let positionSeconds: Double
        let rawDuration: Double
        /// Sound volume 0-100 when the player reported it, nil when the wire
        /// format carried no sixth field.
        let volumePercent: Double?
    }

    /// Parses `name|||artist|||state|||position|||duration[|||volume]`.
    /// Numeric fields accept the decimal comma osascript emits in many
    /// locales. Malformed field counts yield nil so the caller can clear.
    nonisolated static func parseTrackReadout(_ output: String) -> TrackReadout? {
        let parts = output.components(separatedBy: "|||")
        guard parts.count == 5 || parts.count == 6 else { return nil }
        return TrackReadout(
            name: parts[0],
            artist: parts[1],
            state: parts[2],
            positionSeconds: seconds(parts[3]),
            rawDuration: seconds(parts[4]),
            volumePercent: parts.count == 6 ? seconds(parts[5]) : nil
        )
    }

    /// Parses the queue script's `index|||name|||artist` lines. Lines that do
    /// not carry exactly three fields with an integer index and a non-empty
    /// name are dropped rather than guessed at.
    nonisolated static func parseQueue(_ output: String) -> [QueuedTrack] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.components(separatedBy: "|||")
            guard parts.count == 3, let index = Int(parts[0].trimmingCharacters(in: .whitespaces)), !parts[1].isEmpty else { return nil }
            return QueuedTrack(id: index, name: parts[1], artist: parts[2])
        }
    }

    /// True when a track wire format reports the playing state. Anything
    /// malformed or absent is not playing, never a reason to keep the card.
    nonisolated static func reportsPlaying(_ output: String?) -> Bool {
        guard let parts = output?.components(separatedBy: "|||"), parts.count >= 3 else { return false }
        return parts[2].lowercased() == "playing"
    }

    /// osascript prints numbers with the locale's decimal separator, so both
    /// "123.5" and "123,5" must parse. Non-numbers and negatives are zero:
    /// a missing position is the start of the track, not an error.
    nonisolated static func seconds(_ text: String) -> Double {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return 0 }
        return max(0, value)
    }
}

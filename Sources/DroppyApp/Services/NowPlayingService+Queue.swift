import AppKit
import Foundation

/// Playing Next: the queue read, its artwork and the per-position cache.
/// Artwork is keyed by playlist position, so every write path goes through
/// the revision guard plus the explicit cap — decoded images are the largest
/// memory this service can hold.
extension NowPlayingService {
    /// Hard cap on decoded queue artwork entries: twice the queue length, so
    /// even a revision overlap can never grow the cache without bound. Worst
    /// case memory is `queueArtworkLimit` x 96px x 96px x 4 bytes = ~288 KB.
    static let queueArtworkLimit = 8

    func refreshQueue() {
        queueRevision += 1
        let revision = queueRevision
        guard let app = source else { setQueue([], note: "Nothing playing"); return }
        guard app == "Music" else {
            setQueue([], note: "\(app) doesn't share what's next",
                     detail: MediaSourceSupport.queueDetail(forSource: app))
            return
        }
        execute(Self.queueScript(limit: 4), reportsErrors: false) { [weak self] output in
            guard let self, self.queueRevision == revision else { return }
            guard let output else {
                self.setQueue([], note: "Music isn't sharing what's next",
                              detail: MediaSourceSupport.genericQueueDetail)
                return
            }
            if output == "shuffle" {
                self.setQueue([], note: "Shuffle is on, so the order isn't known",
                              detail: MediaSourceSupport.shuffleDetail)
                return
            }
            let tracks = Self.parseQueue(output)
            self.setQueue(tracks, note: tracks.isEmpty ? "Nothing queued after this" : nil)
            self.loadQueueArtwork(tracks, revision: revision)
        }
    }

    func play(_ track: QueuedTrack) {
        guard source == "Music" else { return }
        commandRevision += 1
        run("tell application \"Music\" to play track \(track.id) of current playlist") { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self?.refresh()
                self?.refreshQueue()
            }
        }
    }

    func setQueue(_ tracks: [QueuedTrack], note: String?, detail: String? = nil) {
        if upNext != tracks {
            let stable = Self.unchangedPositions(previous: upNext, next: tracks)
            upNext = tracks
            upNextArtwork = upNextArtwork.filter { stable.contains($0.key) }
        }
        if upNextNote != note { upNextNote = note }
        if queueDetail != detail { queueDetail = detail }
    }

    /// Positions whose track is the same as before. Artwork is keyed by
    /// playlist position, so a new playlist (or a new track at that position)
    /// must not keep the previous track's picture.
    static func unchangedPositions(previous: [QueuedTrack], next: [QueuedTrack]) -> Set<Int> {
        Set(next.compactMap { previous.contains($0) ? $0.id : nil })
    }

    static func queueScript(limit: Int) -> String {
        """
        tell application "Music"
            if player state is stopped then return ""
            if shuffle enabled then return "shuffle"
            set i to index of current track
            set p to current playlist
            set n to count of tracks of p
            set out to ""
            repeat with k from (i + 1) to (i + \(limit))
                if k > n then exit repeat
                set t to track k of p
                set out to out & k & "|||" & (name of t) & "|||" & (artist of t) & linefeed
            end repeat
            return out
        end tell
        """
    }

    private func loadQueueArtwork(_ tracks: [QueuedTrack], revision: Int) {
        for track in tracks where upNextArtwork[track.id] == nil {
            let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("droppy-queue-\(UUID().uuidString).bin")
            let script = """
            tell application "Music"
                set d to raw data of artwork 1 of track \(track.id) of current playlist
                set fh to open for access POSIX file "\(path)" with write permission
                set eof of fh to 0
                write d to fh
                close access fh
                return "ok"
            end tell
            """
            execute(script, reportsErrors: false) { [weak self] result in
                guard let self, result == "ok", self.queueRevision == revision else {
                    try? FileManager.default.removeItem(atPath: path)
                    return
                }
                Task { @MainActor in
                    let image = await ImageDownsampler.load(path: path, maxPixels: ImageDownsampler.queuePixels)
                    try? FileManager.default.removeItem(atPath: path)
                    guard let image, self.queueRevision == revision else { return }
                    self.upNextArtwork[track.id] = image
                    self.evictExcessQueueArtwork()
                }
            }
        }
    }

    /// Enforces `queueArtworkLimit`. Positions no longer in the queue are
    /// always dropped — artwork is keyed by position and only current
    /// positions can render, so a stale entry is pure cost. If everything is
    /// current and still over the cap the furthest upcoming positions go,
    /// because the nearest rows are the ones on screen.
    func evictExcessQueueArtwork() {
        let current = Set(upNext.map(\.id))
        for key in upNextArtwork.keys where !current.contains(key) {
            upNextArtwork.removeValue(forKey: key)
        }
        for key in upNextArtwork.keys.sorted(by: >) {
            if upNextArtwork.count <= Self.queueArtworkLimit { return }
            upNextArtwork.removeValue(forKey: key)
        }
    }

    /// Fixed queue for snapshots, so a render never asks a real player.
    func seedQueueForPreview(_ tracks: [QueuedTrack], note: String? = nil) {
        queueRevision += 1
        setQueue(tracks, note: note)
    }
}

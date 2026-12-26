import AppKit
import Foundation
import SwiftUI

/// One upcoming track. `id` is its position in the player's current playlist.
struct QueuedTrack: Identifiable, Equatable {
    let id: Int
    let name: String
    let artist: String
}

/// Shared now-playing state for Music and Spotify.
/// Polls with osascript on a background process so the UI thread never blocks.
/// Only queries an app that is already running, because `tell application` would launch it.
@MainActor
final class NowPlayingService: ObservableObject {
    static let shared = AppRuntime.isIsolated
        ? NowPlayingService(playersProvider: { [] }, scriptExecutor: { _, done in done(nil) })
        : NowPlayingService()

    @Published private(set) var trackName = "Nothing playing"
    @Published private(set) var artistName = "Open Music or Spotify"
    @Published private(set) var isPlaying = false
    @Published private(set) var source: String?
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var volume: Double = 0.5
    private var volumeUpdateTask: Task<Void, Never>?
    private var volumeRevision = 0
    @Published private(set) var scriptFailure: MediaScriptFailure?
    @Published private(set) var errorMessage: String?
    @Published var artwork: NSImage?
    @Published var artworkTint: Color?
    /// The tracks after this one, for Playing Next. Empty with `upNextNote`
    /// saying why when the player doesn't share them.
    @Published var upNext: [QueuedTrack] = []
    @Published var upNextNote: String?
    /// Why a true upcoming queue is unavailable, when it is. The short label
    /// above is kept verbatim; this carries the honest explanation (e.g. that
    /// Spotify's real queue needs the account-free Web API this build omits).
    @Published var queueDetail: String?
    /// Set only for a browser tab: how the title was read and how sure we are.
    @Published private(set) var browserDetail: String?
    @Published var upNextArtwork: [Int: NSImage] = [:]
    var queueRevision = 0

    private var timer: Timer?
    private(set) var scheduledPollInterval: TimeInterval?
    private var inFlight = false
    private var refreshPending = false
    var commandRevision = 0
    var artworkKey: String?
    var artworkTask: Task<Void, Never>?
    private var appIconCache = BoundedCache<String, NSImage>(maximumEntries: 32)
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var workspaceCenter: NotificationCenter?

    typealias ScriptExecutor = (String, @escaping @MainActor @Sendable (String?) -> Void) -> Void
    typealias ResultExecutor = (String, @escaping @MainActor @Sendable (Result<String?, MediaScriptFailure>) -> Void) -> Void
    private let resultExecutor: ResultExecutor?
    private let scriptExecutor: ScriptExecutor?
    private let playersProvider: (() -> [String])?
    /// Lowest-priority source: a frontmost music tab. Nil in isolated runs.
    private let browserSource: BrowserNowPlaying?
    private let automaticallyPoll: Bool

    init(automaticallyPoll: Bool = true, playerProvider: (() -> String?)? = nil, playersProvider: (() -> [String])? = nil, scriptExecutor: ScriptExecutor? = nil, resultExecutor: ResultExecutor? = nil, browserSource: BrowserNowPlaying? = nil) {
        self.automaticallyPoll = automaticallyPoll
        self.browserSource = browserSource ?? (AppRuntime.isIsolated ? nil : BrowserNowPlaying.shared)
        if let playersProvider {
            self.playersProvider = playersProvider
        } else if let playerProvider {
            self.playersProvider = { playerProvider().map { [$0] } ?? [] }
        } else {
            self.playersProvider = nil
        }
        self.resultExecutor = resultExecutor
        self.scriptExecutor = scriptExecutor
        guard automaticallyPoll else { return }
        // No player means no media timer. Workspace events wake us immediately
        // when a supported app starts and clear its state when it quits.
        let center = NSWorkspace.shared.notificationCenter
        workspaceCenter = center
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor in self?.playerLifecycleChanged(bundleIdentifier: bundleID) }
            })
        }

        // Both players announce track and play/pause changes, so those show at
        // once and the poll only has to keep the elapsed time moving.
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            playerObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    isolated deinit {
        timer?.invalidate()
        artworkTask?.cancel()
        volumeUpdateTask?.cancel()
        if let workspaceCenter {
            lifecycleObservers.forEach { workspaceCenter.removeObserver($0) }
        }
        playerObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    func playerLifecycleChanged(bundleIdentifier: String?) {
        guard bundleIdentifier == "com.spotify.client" || bundleIdentifier == "com.apple.Music" else { return }
        refresh()
    }

    private var playerObservers: [NSObjectProtocol] = []
    /// What is on screen showing the elapsed time (open island, floating player).
    private var watchers: Set<String> = []

    /// Called as views that show the scrubber appear and go away.
    func setWatched(_ key: String, _ watched: Bool) {
        let before = watchers.isEmpty
        if watched { watchers.insert(key) } else { watchers.remove(key) }
        guard before != watchers.isEmpty else { return }
        adjustPolling()
        if watched { refresh() }
    }

    /// The poll interval for a state. Track and play/pause changes arrive as
    /// notifications, so only a visible scrubber needs the fast poll.
    nonisolated static func pollInterval(hasSource: Bool, isPlaying: Bool, watched: Bool) -> TimeInterval {
        guard hasSource else { return 30 }
        guard isPlaying else { return 15 }
        return watched ? 1.5 : 8
    }

    /// Adaptive polling: fast while playing, slow while paused, very slow when idle.
    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        scheduledPollInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.media.poll")
        self.timer = timer
    }

    private func adjustPolling() {
        guard automaticallyPoll else { return }
        guard let source else {
            // Nothing playing, but a browser tab can start at any time and has
            // no change notification. Keep a slow tick only while opted in.
            if browserSource?.isEnabled == true {
                if scheduledPollInterval != 5 { schedule(5) }
            } else {
                timer?.invalidate()
                timer = nil
                scheduledPollInterval = nil
            }
            return
        }
        var next = Self.pollInterval(hasSource: true, isPlaying: isPlaying, watched: !watchers.isEmpty)
        // Tab titles change without a distribution notification, so poll a
        // browser source a little faster than a paused Music/Spotify player.
        if BrowserNowPlaying.isBrowserSource(source) { next = 5 }
        if scheduledPollInterval.map({ abs(next - $0) > 0.1 }) ?? true {
            schedule(next)
        }
    }

    /// Kept for source compatibility with views that start and stop on appear.
    func start() { refresh() }
    func stop() {}

    /// The icon of the app that is playing, cached per source.
    func sourceIcon(for source: String) -> NSImage? {
        if let cached = appIconCache[source] { return cached }
        let bundleID: String
        if source == "Spotify" { bundleID = "com.spotify.client" }
        else if source == "Music" { bundleID = "com.apple.Music" }
        else if let browser = BrowserRegistry.target(forDisplayName: source) { bundleID = browser.bundleID }
        else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        appIconCache.insert(icon, forKey: source)
        return icon
    }

    var progress: Double {
        guard duration.isFinite, elapsed.isFinite, duration > 0 else { return 0 }
        return min(1, max(0, elapsed / duration))
    }

    func playPause() { send("playpause") }
    func next() { send("next track") }
    func previous() { send("previous track") }

    func setVolume(_ fraction: Double) {
        guard let app = source, fraction.isFinite, Self.isTransportable(app) else { return }
        volume = min(1, max(0, fraction))
        let target = Int((volume * 100).rounded())
        volumeUpdateTask?.cancel()
        volumeRevision += 1
        let revision = volumeRevision
        volumeUpdateTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self else { return }
            // A player can take over during the debounce; don't set the old
            // app's volume and don't hold back the new source's volume reads.
            guard self.source == app else {
                self.volumeUpdateTask = nil
                return
            }
            self.commandRevision += 1
            self.run("tell application \"\(app)\" to set sound volume to \(target)") { [weak self] in
                guard let self, self.volumeRevision == revision else { return }
                self.volumeUpdateTask = nil
                self.refresh()
            }
        }
    }

    func seek(toFraction fraction: Double) {
        guard let app = source, duration.isFinite, duration > 0, fraction.isFinite, Self.isTransportable(app) else { return }
        commandRevision += 1
        let target = duration * min(1, max(0, fraction))
        run("tell application \"\(app)\" to set player position to \(target)") { [weak self] in self?.refresh() }
    }

    /// Only Music and Spotify accept our transport AppleScript. A browser tab
    /// is read-only, so never send it a player command.
    private static func isTransportable(_ app: String) -> Bool {
        app == "Music" || app == "Spotify"
    }

    private func send(_ command: String) {
        guard let app = source, Self.isTransportable(app) else { return }
        commandRevision += 1
        run("tell application \"\(app)\" to \(command)") { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard !inFlight else { refreshPending = true; return }
        defer { adjustPolling() }
        let revision = commandRevision
        let running = runningPlayers()
        guard !running.isEmpty else {
            resolveFallback(revision: revision)
            return
        }

        inFlight = true
        // Ask the app we're already showing first, so a paused source stays put,
        // but switch when another running player is the one actually playing.
        var ordered = running
        if let source, let index = ordered.firstIndex(of: source) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        poll(ordered, fallback: nil, revision: revision)
    }

    private func trackScript(for app: String) -> String {
        """
        tell application "\(app)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & "|||" & (artist of t) & "|||" & (player state as string) & "|||" & (player position as string) & "|||" & ((duration of t) as string) & "|||" & (sound volume as string)
        end tell
        """
    }


    private func poll(_ apps: [String], fallback: (app: String, output: String)?, revision: Int) {
        let app = apps[0]
        execute(trackScript(for: app)) { [weak self] output in
            guard let self else { return }
            let remaining = Array(apps.dropFirst())
            if !remaining.isEmpty, !Self.reportsPlaying(output) {
                let paused = output.flatMap { $0.isEmpty ? nil : (app: app, output: $0) }
                self.poll(remaining, fallback: fallback ?? paused, revision: revision)
                return
            }
            if Self.reportsPlaying(output) || fallback == nil {
                self.apply(output, from: app, revision: revision)
            } else if let fallback {
                self.apply(fallback.output, from: fallback.app, revision: revision)
            }
        }
    }

    private func apply(_ output: String?, from app: String, revision: Int) {
        inFlight = false
        defer {
            adjustPolling()
            if refreshPending {
                refreshPending = false
                refresh()
            }
        }
        guard revision == commandRevision else { refreshPending = true; return }
        guard let output, !output.isEmpty else {
            clearTrack(source: app)
            return
        }
        guard let readout = Self.parseTrackReadout(output) else { clearTrack(source: app); return }
        if let volumePercent = readout.volumePercent, volumePercent.isFinite, volumeUpdateTask == nil {
            let volume = min(1, max(0, volumePercent / 100))
            if self.volume != volume { self.volume = volume }
        }
        if source != app { source = app }
        if trackName != readout.name { trackName = readout.name }
        if artistName != readout.artist { artistName = readout.artist }
        let playing = readout.state.lowercased() == "playing"
        if isPlaying != playing { isPlaying = playing }
        if self.elapsed != readout.positionSeconds { self.elapsed = readout.positionSeconds }
        // Spotify reports duration in milliseconds, Music in seconds.
        let duration = app == "Spotify" ? readout.rawDuration / 1000 : readout.rawDuration
        if self.duration != duration { self.duration = duration }
        if errorMessage != nil { errorMessage = nil }
        if browserDetail != nil { browserDetail = nil }

        let key = "\(app)|\(readout.name)|\(readout.artist)"
        if key != artworkKey {
            artworkKey = key
            updateArtwork(nil)
            loadArtwork(app: app, key: key)
        }
    }


    private func clearTrack(source: String?) {
        artworkTask?.cancel()
        artworkTask = nil
        if self.source != source {
            volumeUpdateTask?.cancel()
            volumeUpdateTask = nil
        }
        if self.source != source { self.source = source }
        if isPlaying { isPlaying = false }
        if trackName != "Nothing playing" { trackName = "Nothing playing" }
        if artistName != "Open Music or Spotify" { artistName = "Open Music or Spotify" }
        if elapsed != 0 { elapsed = 0 }
        if duration != 0 { duration = 0 }
        if artwork != nil { updateArtwork(nil) }
        artworkKey = nil
        if browserDetail != nil { browserDetail = nil }
        if source == nil {
            if errorMessage != nil { errorMessage = nil }
            if scriptFailure != nil { scriptFailure = nil }
            if !upNext.isEmpty || upNextNote != "Nothing playing" || queueDetail != nil {
                setQueue([], note: "Nothing playing")
            }
        }
    }

    /// Music/Spotify are always preferred: while either is running it owns the
    /// source, stopped or not. Only when neither is running do we ask the
    /// (opt-in, frontmost-only) browser source, and if that has nothing we
    /// clear the card as before.
    private func resolveFallback(revision: Int) {
        guard let browserSource else {
            clearTrack(source: nil)
            return
        }
        inFlight = true
        browserSource.probe { [weak self] candidate in
            guard let self else { return }
            self.inFlight = false
            defer {
                self.adjustPolling()
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                }
            }
            guard revision == self.commandRevision else {
                self.refreshPending = true
                return
            }
            guard let candidate else {
                self.clearTrack(source: nil)
                return
            }
            self.applyBrowser(candidate)
        }
    }

    private func applyBrowser(_ candidate: BrowserMetadataParser.Candidate) {
        if source != candidate.source { source = candidate.source }
        if trackName != candidate.title { trackName = candidate.title }
        if artistName != candidate.artist { artistName = candidate.artist }
        // A tab title cannot tell us play/pause, position, duration or volume.
        if isPlaying { isPlaying = false }
        if elapsed != 0 { elapsed = 0 }
        if duration != 0 { duration = 0 }
        artworkKey = nil
        updateArtwork(nil)
        if errorMessage != nil { errorMessage = nil }
        if scriptFailure != nil { scriptFailure = nil }
        let detail = BrowserMetadataParser.detail(for: candidate)
        if browserDetail != detail { browserDetail = detail }
        setQueue([], note: L10n.s("Browser tabs don't share what's next"),
                 detail: MediaSourceSupport.genericQueueDetail)
    }

    /// Supported players that are already running (never launches one).
    private func runningPlayers() -> [String] {
        if let playersProvider { return playersProvider() }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var players: [String] = []
        if running.contains("com.spotify.client") { players.append("Spotify") }
        if running.contains("com.apple.Music") { players.append("Music") }
        return players
    }

    func run(_ script: String, completion: @escaping @MainActor @Sendable () -> Void) {
        execute(script) { _ in
            Task { @MainActor in completion() }
        }
    }

    func execute(_ script: String, reportsErrors: Bool = true, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        if let scriptExecutor { scriptExecutor(script, completion); return }
        let finish: @MainActor @Sendable (Result<String?, MediaScriptFailure>) -> Void = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let output):
                if reportsErrors {
                    if self.scriptFailure != nil { self.scriptFailure = nil }
                    if self.errorMessage != nil { self.errorMessage = nil }
                }
                completion(output)
            case .failure(let failure):
                if reportsErrors {
                    if self.scriptFailure != failure { self.scriptFailure = failure }
                    if self.errorMessage != failure.message { self.errorMessage = failure.message }
                }
                completion(nil)
            }
        }
        if let resultExecutor { resultExecutor(script, finish) }
        else { MediaScriptRunner.run(script, completion: finish) }
    }
}

import XCTest
@testable import DroppyApp

/// RegressionTests — the media cluster: now-playing wire parsing, playback
/// state, controls, volume debounce and player precedence. Runtime test
/// discovery picks up extension methods; the pattern is established in
/// ClipAvailabilityTests+HostedRowsAndIcons.
extension RegressionTests {
    @MainActor
    func testMediaNumbersHandleLocaleAndInvalidValues() {
        XCTAssertEqual(NowPlayingService.seconds("123,5"), 123.5)
        XCTAssertEqual(NowPlayingService.seconds("123.5"), 123.5)
        for invalid in ["nan", "inf", "-1", "broken", ""] {
            XCTAssertEqual(NowPlayingService.seconds(invalid), 0)
        }
        XCTAssertEqual(PlayerProgressBar.clock(0), "0:00")
        XCTAssertEqual(PlayerProgressBar.clock(59.4), "0:59")
        XCTAssertEqual(PlayerProgressBar.clock(59.6), "1:00")
        XCTAssertEqual(PlayerProgressBar.clock(125), "2:05")
        for nonPositiveOrInvalid in [-5.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(PlayerProgressBar.clock(nonPositiveOrInvalid), "0:00")
        }
        XCTAssertFalse(PlayerProgressBar.clock(1e20).isEmpty, "huge timestamps must clamp rather than trap")
    }

    @MainActor
    func testStoppedPlaybackClearsTrackAndTimeline() {
        var output = "Song|||Artist|||playing|||45|||200000"
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Spotify" }, scriptExecutor: { script, done in
            done(script.contains("set t to current track") ? output : nil)
        })
        player.refresh()
        XCTAssertEqual(player.trackName, "Song")
        XCTAssertEqual(player.duration, 200)
        XCTAssertTrue(player.isPlaying)
        output = ""
        player.refresh()
        XCTAssertEqual(player.trackName, "Nothing playing")
        XCTAssertEqual(player.elapsed, 0)
        XCTAssertEqual(player.duration, 0)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.artwork)
    }

    @MainActor
    func testMediaControlsRouteAndClampSeek() {
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            commands.append(script)
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200" : nil)
        })
        player.refresh()
        player.playPause()
        player.next()
        player.previous()
        player.seek(toFraction: 2)
        player.seek(toFraction: -1)
        player.seek(toFraction: .nan)
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to playpause" })
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to next track" })
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to previous track" })
        XCTAssertTrue(commands.contains { $0.hasSuffix("set player position to 200.0") })
        XCTAssertTrue(commands.contains { $0.hasSuffix("set player position to 0.0") })
        XCTAssertFalse(commands.contains { $0.contains("nan") })
    }

    @MainActor
    func testUnchangedMediaPollDoesNotPublishAgain() {
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200" : nil)
        })
        player.refresh()
        var changes = 0
        let observation = player.objectWillChange.sink { changes += 1 }
        player.refresh()
        XCTAssertEqual(changes, 0)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testPlayerVolumeReadsClampsAndDebouncesChanges() async throws {
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            commands.append(script)
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200|||80" : nil)
        })
        player.refresh()
        XCTAssertEqual(player.volume, 0.8)
        player.setVolume(0.1)
        player.setVolume(0.3)
        player.setVolume(2)
        XCTAssertEqual(player.volume, 1)
        try await Task.sleep(for: .milliseconds(250))
        let changes = commands.filter { $0.contains("set sound volume") }
        XCTAssertEqual(changes, ["tell application \"Music\" to set sound volume to 100"])
    }

    @MainActor
    func testVolumeDebounceDoesNotCommandAFormerSource() async throws {
        var playing = "Music"
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { ["Spotify", "Music"] }, scriptExecutor: { script, done in
            commands.append(script)
            for app in ["Spotify", "Music"] where script.contains("tell application \"\(app)\"") && script.contains("current track") {
                done("\(app) Song|||Artist|||\(playing == app ? "playing" : "paused")|||10|||200|||80")
                return
            }
            done(nil)
        })
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        playing = "Spotify"
        player.setVolume(0.9)
        player.refresh()
        XCTAssertEqual(player.source, "Spotify")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(commands.contains { $0.contains("set sound volume") && $0.contains("\"Music\"") },
                       "a queued volume change must not land on the app that lost playback")
    }

    @MainActor
    func testPlayingAppWinsWhenBothPlayersRun() {
        var states = ["Spotify": "paused", "Music": "playing"]
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { ["Spotify", "Music"] }, scriptExecutor: { script, done in
            for (app, state) in states where script.contains("tell application \"\(app)\"") && script.contains("set t to current track") {
                done("\(app) song|||Artist|||\(state)|||10|||200")
                return
            }
            done(nil)
        })
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        XCTAssertTrue(player.isPlaying)

        // Once Music pauses too, stay on it rather than jumping back to Spotify.
        states["Music"] = "paused"
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        XCTAssertFalse(player.isPlaying)

        states["Spotify"] = "playing"
        player.refresh()
        XCTAssertEqual(player.source, "Spotify")
        XCTAssertEqual(player.trackName, "Spotify song")
    }
}

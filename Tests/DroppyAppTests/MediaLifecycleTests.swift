import XCTest
@testable import DroppyApp

final class MediaLifecycleTests: XCTestCase {
    @MainActor
    func testNoPlayerHasNoTimerAndLifecycleRestartsThenStopsPolling() {
        var running: [String] = []
        var queries = 0
        let player = NowPlayingService(playersProvider: { running }, scriptExecutor: { _, completion in
            queries += 1
            completion("") // Running but stopped: still watch for playback.
        })
        XCTAssertNil(player.scheduledPollInterval)
        XCTAssertNil(player.source)
        XCTAssertEqual(queries, 0)

        running = ["Music"]
        player.playerLifecycleChanged(bundleIdentifier: "unrelated.app")
        XCTAssertEqual(queries, 0)
        player.playerLifecycleChanged(bundleIdentifier: "com.apple.Music")
        XCTAssertEqual(player.source, "Music")
        XCTAssertEqual(player.scheduledPollInterval, 15)

        running = []
        player.playerLifecycleChanged(bundleIdentifier: "com.apple.Music")
        XCTAssertNil(player.source)
        XCTAssertNil(player.scheduledPollInterval)
        XCTAssertEqual(queries, 1)

        running = ["Spotify"]
        player.playerLifecycleChanged(bundleIdentifier: "com.spotify.client")
        XCTAssertEqual(player.source, "Spotify")
        XCTAssertEqual(player.scheduledPollInterval, 15)
    }

    @MainActor
    func testQuitDuringPendingReadClearsTrackAndStopsTimerWhenReadReturns() {
        var running = ["Music"]
        var reply: (@MainActor (String?) -> Void)?
        let player = NowPlayingService(playersProvider: { running }, scriptExecutor: { _, completion in
            reply = completion
        })
        running = []
        player.playerLifecycleChanged(bundleIdentifier: "com.apple.Music")
        reply?("Old track|||Artist|||paused|||1|||10|||50")
        XCTAssertNil(player.source)
        XCTAssertEqual(player.trackName, "Nothing playing")
        XCTAssertNil(player.scheduledPollInterval)
    }

}

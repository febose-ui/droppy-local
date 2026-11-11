import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class MediaPermissionTests: XCTestCase {
    func testDeniedAccessIsSpecificAndRetryClearsItOnSuccess() throws {
        var denied = true
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, resultExecutor: { script, done in
            if script.contains("set t to current track") {
                done(denied ? .failure(.automationDenied) : .success("Song|||Artist|||paused|||0|||100"))
            } else { done(.success(nil)) }
        })
        player.refresh()
        XCTAssertEqual(player.scriptFailure, .automationDenied)
        XCTAssertTrue(player.errorMessage?.contains("Automation") == true)
        let renderer = ImageRenderer(content: MediaRecoveryRow(player: player).padding().frame(width: 400))
        XCTAssertNotNil(renderer.nsImage)
        denied = false
        player.refresh()
        XCTAssertNil(player.errorMessage)
        XCTAssertNil(player.scriptFailure)
        XCTAssertEqual(player.trackName, "Song")
    }

    func testErrorEnvelopeDoesNotMistakeTrackTextForDeniedAccess() {
        if case .failure(let error) = MediaScriptRunner.decode(MediaScriptRunner.errorPrefix + "-1743", status: 0) {
            XCTAssertEqual(error, .automationDenied)
        } else { XCTFail("Expected a denied-access error") }
        let track = MediaScriptRunner.errorPrefix + "-1743|||Artist|||playing|||0|||100"
        XCTAssertEqual(try? MediaScriptRunner.decode(track, status: 0).get(), track)
        if case .failure(let error) = MediaScriptRunner.decode("", status: 1) { XCTAssertEqual(error, .unavailable) }
        else { XCTFail("Expected process failure") }
    }

    func testNativeRunnerPreservesSuccessfulMetadataWithoutContactingAnyApp() async {
        let result = await withCheckedContinuation { continuation in
            MediaScriptRunner.run("return \"Song|||Artist|||paused|||0|||100\"") { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(try? result.get(), "Song|||Artist|||paused|||0|||100")
    }

    func testNativeRunnerReportsNumericErrorWithoutContactingAnyApp() async {
        let result = await withCheckedContinuation { continuation in
            MediaScriptRunner.run("error number -1743") { continuation.resume(returning: $0) }
        }
        if case .failure(let error) = result { XCTAssertEqual(error, .automationDenied) }
        else { XCTFail("Pure local AppleScript error should be reported") }
    }
}

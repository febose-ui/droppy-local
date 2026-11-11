import XCTest
@testable import DroppyApp

@MainActor
final class TimerInputTests: XCTestCase {
    func testMalformedLyricsDoNotCreateNonfiniteOrNegativeTimestamps() {
        let parsed = LyricsService.parseLRC("[nan:00]bad\n[00:nan]bad\n[00:inf]bad\n[-1:00]bad\n[00:-1]bad\n[00:60]bad\n[00::01]bad\n[00:01.25]good")
        XCTAssertEqual(parsed, [.init(time: 1.25, text: "good")])
    }
}

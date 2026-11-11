import XCTest
@testable import DroppyApp

@MainActor
final class TimerInputTests: XCTestCase {
    func testExtremeMinuteInputsCannotOverflowAndStayWithinBounds() {
        let timer = TimerService(playAlarm: {})
        timer.setPreset(minutes: Int.max)
        XCTAssertEqual(timer.remaining, TimerService.maximumDuration)
        XCTAssertEqual(timer.formattedTime, "24:00:00")
        timer.adjust(minutes: Int.min)
        XCTAssertEqual(timer.remaining, 0)
        timer.adjust(minutes: Int.max)
        XCTAssertEqual(timer.remaining, TimerService.maximumDuration)
        timer.setPreset(minutes: -1)
        XCTAssertEqual(timer.remaining, 0)
        timer.start()
        XCTAssertFalse(timer.isRunning)
    }

    func testCountdownDoesNotShowZeroEarlyAndAlarmsOnlyOnce() {
        var date = Date(timeIntervalSince1970: 100)
        var alarms = 0
        let timer = TimerService(now: { date }, playAlarm: { alarms += 1 })
        defer { timer.pause() }
        timer.setPreset(minutes: 1)
        timer.start()
        date += 0.2
        timer.tick()
        XCTAssertEqual(timer.formattedTime, "01:00")
        date += 59.1
        timer.tick()
        XCTAssertEqual(timer.formattedTime, "00:01")
        XCTAssertEqual(alarms, 0)
        date += 1
        timer.tick()
        timer.tick()
        XCTAssertEqual(timer.formattedTime, "00:00")
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(alarms, 1)
    }

    func testStopwatchUsesWholeElapsedSecondsAndClampsNegativeElapsed() {
        var date = Date(timeIntervalSince1970: 100)
        let timer = TimerService(now: { date }, playAlarm: {})
        defer { timer.pause() }
        timer.mode = .stopwatch
        timer.start()
        date += 1.9
        timer.tick()
        XCTAssertEqual(timer.formattedTime, "00:01")
        date -= 10
        timer.tick()
        XCTAssertEqual(timer.stopwatchElapsed, 0)
    }

    func testMalformedLyricsDoNotCreateNonfiniteOrNegativeTimestamps() {
        let parsed = LyricsService.parseLRC("[nan:00]bad\n[00:nan]bad\n[00:inf]bad\n[-1:00]bad\n[00:-1]bad\n[00:60]bad\n[00::01]bad\n[00:01.25]good")
        XCTAssertEqual(parsed, [.init(time: 1.25, text: "good")])
    }
}

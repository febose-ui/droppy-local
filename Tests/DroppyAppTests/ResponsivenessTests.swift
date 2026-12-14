import XCTest
import os
@testable import DroppyApp

private struct WatchdogProbeCounts: Sendable {
    var pings = 0
    var answers = 0
    var writes = 0
    var mainBlocked = false
}

final class ResponsivenessTests: XCTestCase {
    func testBackgroundTickerFiresOffMainAndStops() {
        let fired = expectation(description: "tick")
        fired.assertForOverFulfill = false
        let offMain = TickerMemory(false)
        let ticker = BackgroundTicker(label: "test.ticker", interval: 0.05, leeway: 0.01) {
            offMain.value = !Thread.isMainThread
            fired.fulfill()
        }
        wait(for: [fired], timeout: 2)
        ticker.cancel()
        XCTAssertTrue(offMain.value)
    }

    @MainActor
    func testNapGateHoldsUntilEveryHolderLetsGo() {
        let gate = NapGate()
        XCTAssertFalse(gate.isHeld)
        gate.hold("a", true)
        gate.hold("b", true)
        XCTAssertTrue(gate.isHeld)
        gate.hold("a", false)
        XCTAssertTrue(gate.isHeld)
        gate.hold("b", false)
        XCTAssertFalse(gate.isHeld)
        gate.hold("b", false)
        XCTAssertFalse(gate.isHeld)
    }

    func testWatchdogLogsAStall() throws {
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyWatchdog-\(UUID().uuidString)/hangs.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent()) }

        let firstAnswered = expectation(description: "first watchdog ping answered")
        let wrote = expectation(description: "watchdog wrote a stall")
        let counts = OSAllocatedUnfairLock(initialState: WatchdogProbeCounts())
        let watchdog = MainThreadWatchdog(threshold: 0.01, logURL: log) { event in
            let outcome = counts.withLock { counts -> (answer: Bool, write: Bool) in
                if event == "ping" { counts.pings += 1 }
                if event == "answered" { counts.answers += 1 }
                if event == "wrote" { counts.writes += 1 }
                return (
                    answer: event == "answered" && counts.answers == 1,
                    write: event == "wrote" && counts.writes == 1
                )
            }
            if outcome.answer { firstAnswered.fulfill() }
            if outcome.write { wrote.fulfill() }
        }

        // Drive the probe cycles directly. A helper thread waits until main is
        // deliberately blocked before placing the second ping, and the probe's
        // ping count proves that the ping really arrived before main resumes.
        watchdog.pingNow()
        wait(for: [firstAnswered], timeout: 2)
        let baselinePings = counts.withLock { $0.pings }
        Thread.detachNewThread {
            while !counts.withLock({ $0.mainBlocked }) {
                Thread.sleep(forTimeInterval: 0.001)
            }
            watchdog.pingNow()
        }
        counts.withLock { $0.mainBlocked = true }
        let deadline = Date().addingTimeInterval(2)
        while counts.withLock({ $0.pings }) == baselinePings, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertGreaterThan(counts.withLock { $0.pings }, baselinePings, "watchdog ping did not arrive while main was blocked")
        wait(for: [wrote], timeout: 2)
        watchdog.stop()
        let text = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(text.contains("main thread stalled"), text)
    }

    @MainActor
    func testOnMainRunsAtOnceOnMain() {
        var ran = false
        onMain { ran = true }
        XCTAssertTrue(ran)
    }

    func testOnMainHopsFromABackgroundCallbackWithoutTrapping() {
        let done = expectation(description: "hopped")
        DispatchQueue.global().async {
            onMain {
                XCTAssertTrue(Thread.isMainThread)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
    }
}

@MainActor
final class NotchPointerTests: XCTestCase {
    private let island = NSRect(x: 500, y: 700, width: 460, height: 200) // top edge at y = 900

    func testPointerAgainstTheTopOfTheScreenStaysOnTheIsland() {
        XCTAssertFalse(island.contains(NSPoint(x: 700, y: 900)), "the old test dropped the top edge")
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 700, y: 900), frame: island))
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 960, y: 900), frame: island), "top corner")
    }

    func testSmallWobblePastAnEdgeIsForgivenButLeavingIsNot() {
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 700, y: 690), frame: island))
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 970, y: 800), frame: island))
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 700, y: 650), frame: island))
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 1000, y: 800), frame: island))
    }

    func testLeavingWaitsLongerByDefault() {
        XCTAssertGreaterThanOrEqual(NotchPanel.defaultCollapseDelay, 0.5)
    }
}

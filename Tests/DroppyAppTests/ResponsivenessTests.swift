import XCTest
@testable import DroppyApp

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
        let watchdog = MainThreadWatchdog(threshold: 0.3, logURL: log)
        watchdog.start()
        // Let it send its first ping, then hold the main thread past the threshold.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        Thread.sleep(forTimeInterval: 0.6)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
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

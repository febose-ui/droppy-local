import XCTest
@testable import DroppyApp

final class PerfBudgetTests: XCTestCase {
    func testLoadScaleMathFloorCapAndInvalidInput() {
        XCTAssertEqual(PerfBudget.scale(loadAverage: 0, processorCount: 10), 1)
        XCTAssertEqual(PerfBudget.scale(loadAverage: 5, processorCount: 10), 1)
        XCTAssertEqual(PerfBudget.scale(loadAverage: 20, processorCount: 10), 2)
        XCTAssertEqual(PerfBudget.scale(loadAverage: 100, processorCount: 10), 4, "the documented 4x cap prevents unbounded budgets")
        XCTAssertEqual(PerfBudget.scale(loadAverage: 20, processorCount: 10, floor: 1.5), 2)
        XCTAssertEqual(PerfBudget.scale(loadAverage: 1, processorCount: 10, floor: 1.5), 1.5)
        XCTAssertEqual(PerfBudget.scale(loadAverage: .nan, processorCount: 10), 1)
    }

    func testProcessLoadAverageIsReadOncePerProcess() {
        let first = PerfBudget.processLoadAverage
        let second = PerfBudget.processLoadAverage
        XCTAssertEqual(first, second)
        XCTAssertGreaterThanOrEqual(first, 0)
        XCTAssertGreaterThanOrEqual(PerfBudget.processLoadScale, 1)
        XCTAssertLessThanOrEqual(PerfBudget.processLoadScale, 4)
    }

    func testThreadCPUMeasurementCountsWorkButNotSleep() {
        let slept = PerfBudget.measureThreadCPUMs {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertLessThan(slept, 5, "a sleeping thread must not accumulate meaningful CPU")

        var value = 0
        let worked = PerfBudget.measureThreadCPUMs {
            for index in 0..<200_000 { value += index % 17 }
        }
        XCTAssertGreaterThan(value, 0)
        XCTAssertGreaterThan(worked, 0.05, "a CPU loop must accumulate measurable thread CPU")
    }

    func testMinimumCpuMeasurementRunsTheRequestedPasses() {
        var runs = 0
        let elapsed = PerfBudget.measureMinThreadCPUMs(3) {
            runs += 1
        }
        XCTAssertEqual(runs, 3)
        XCTAssertGreaterThanOrEqual(elapsed, 0)
    }
}

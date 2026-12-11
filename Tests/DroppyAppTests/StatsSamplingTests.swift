import XCTest
@testable import DroppyApp

private actor ControlledStatsSampler: SystemStatsSampling {
    private var pending: [CheckedContinuation<SystemStatsService.Sample, Never>] = []
    private(set) var calls = 0
    func sample() async -> SystemStatsService.Sample {
        calls += 1
        return await withCheckedContinuation { pending.append($0) }
    }
    func finish(_ index: Int, sequence: UInt64, cpu: Double,
                monotonicTime: TimeInterval = SystemStatsService.monotonicTime(),
                received: UInt64 = 0, at: Date = Date()) {
        pending[index].resume(returning: .init(battery: .init(), memory: .init(), cpu: cpu,
            counters: .init(received: received), disk: nil, at: at, sequence: sequence, monotonicTime: monotonicTime))
    }
}

@MainActor
final class StatsSamplingTests: XCTestCase {
    private func waitForCalls(_ count: Int, in sampler: ControlledStatsSampler) async {
        for _ in 0..<200 {
            if await sampler.calls >= count { return }
            await Task.yield()
        }
        XCTFail("Sampler did not receive request")
    }

    func testLateOlderResultCannotOverwriteNewerStats() async {
        let sampler = ControlledStatsSampler()
        let stats = SystemStatsService(startPolling: false, sampler: sampler)
        let first = stats.refresh()
        await waitForCalls(1, in: sampler)
        let second = stats.refresh()
        await waitForCalls(2, in: sampler)
        await sampler.finish(1, sequence: 2, cpu: 0.8)
        await second?.value
        XCTAssertEqual(stats.cpuUsageFraction, 0.8)
        await sampler.finish(0, sequence: 1, cpu: 0.2)
        await first?.value
        XCTAssertEqual(stats.cpuUsageFraction, 0.8)
        XCTAssertEqual(stats.cpuHistory.count, 1)
    }

    func testStoppingDiscardsAnInFlightRead() async {
        let sampler = ControlledStatsSampler()
        let stats = SystemStatsService(startPolling: false, sampler: sampler)
        let pending = stats.refresh()
        await waitForCalls(1, in: sampler)
        stats.stop()
        await sampler.finish(0, sequence: 1, cpu: 0.9)
        await pending?.value
        XCTAssertEqual(stats.cpuUsageFraction, 0)
        XCTAssertTrue(stats.cpuHistory.isEmpty)
    }

    func testWallClockCorrectionCannotCreateANetworkRateSpike() async {
        let sampler = ControlledStatsSampler()
        let stats = SystemStatsService(startPolling: false, sampler: sampler)
        let first = stats.refresh()
        await waitForCalls(1, in: sampler)
        await sampler.finish(0, sequence: 1, cpu: 0, monotonicTime: 100, received: 1024, at: Date(timeIntervalSince1970: 1000))
        await first?.value
        let next = stats.refresh()
        await waitForCalls(2, in: sampler)
        await sampler.finish(1, sequence: 2, cpu: 0, monotonicTime: 102, received: 3072, at: Date(timeIntervalSince1970: 10))
        await next?.value
        XCTAssertEqual(stats.currentDownloadKBps, 1, accuracy: 0.001)
    }

    func testNetworkLabelUsesInterfaceMediumRatherThanBSDName() {
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en0"], typesByBSDName: ["en0": .ethernet]),
            "Ethernet"
        )
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en2"], typesByBSDName: ["en2": .wifi]),
            "Wi-Fi"
        )
    }

    func testNetworkLabelStaysOfflineWithoutActiveInterfaces() {
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: [], typesByBSDName: ["en0": .wifi]),
            "Offline"
        )
    }

    func testNetworkLabelDoesNotGuessWhenInterfaceMediumIsUnknown() {
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en0"], typesByBSDName: [:]),
            "Connected"
        )
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en3"], typesByBSDName: ["en3": .other]),
            "Connected"
        )
    }

    func testNetworkLabelGivesEthernetDeterministicPrecedenceOverWiFi() {
        let types: [String: SystemStatsService.NetworkInterfaceMedium] = ["en0": .wifi, "en1": .ethernet]
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en0", "en1"], typesByBSDName: types),
            "Ethernet"
        )
        XCTAssertEqual(
            SystemStatsService.networkConnectionLabel(activeNames: ["en1", "en0"], typesByBSDName: types),
            "Ethernet"
        )
    }


    func testNetworkRatesUseCounterDeltasOverElapsedTime() {
        let previous = SystemStatsService.NetworkCounters(received: 2048, sent: 1024)
        let current = SystemStatsService.NetworkCounters(received: 4096, sent: 3072)
        let rates = SystemStatsService.networkRatesKBps(previous: previous, current: current, elapsed: 2)
        XCTAssertEqual(rates.download, 1, accuracy: 0.0001)
        XCTAssertEqual(rates.upload, 1, accuracy: 0.0001)
    }

    func testNetworkRatesTreatCounterResetAsNoTraffic() {
        let previous = SystemStatsService.NetworkCounters(received: 10_000, sent: 8_000)
        let current = SystemStatsService.NetworkCounters(received: 512, sent: 256)
        let rates = SystemStatsService.networkRatesKBps(previous: previous, current: current, elapsed: 2)
        XCTAssertEqual(rates.download, 0)
        XCTAssertEqual(rates.upload, 0)
    }

    func testInitialBatteryMatchesPowerSourceBeforeFirstAsyncSample() {
        let stats = SystemStatsService(startPolling: false)
        XCTAssertEqual(stats.battery, SystemStatsService.readRealBattery())
    }

    func testInjectedBatteryReaderStillWinsOverThePowerSourceRead() {
        let injected = BatterySnapshot(hasBattery: true, level: 42, isCharging: true, isPluggedIn: true)
        let stats = SystemStatsService(batteryReader: { injected }, startPolling: false)
        XCTAssertEqual(stats.battery, injected)
    }
}

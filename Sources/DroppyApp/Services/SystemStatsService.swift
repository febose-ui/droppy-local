import Foundation
import IOKit.ps
import Darwin
import MachO
import SwiftUI
import SystemConfiguration

public struct BatterySnapshot: Equatable, Sendable {
    public var hasBattery: Bool
    public var level: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var timeRemainingMinutes: Int?

    public var statusDescription: String {
        if isCharging {
            if let mins = timeRemainingMinutes, mins > 0 {
                let h = mins / 60
                let m = mins % 60
                return h > 0 ? "Charging · \(h)h \(m)m to full" : "Charging · \(m)m to full"
            }
            return "Charging"
        } else if isPluggedIn {
            return "Power adapter"
        } else if let mins = timeRemainingMinutes, mins > 0 {
            let h = mins / 60
            let m = mins % 60
            return h > 0 ? "\(h)h \(m)m remaining" : "\(m)m remaining"
        } else {
            return "On battery"
        }
    }

    /// Battery glyph matched to the charge level.
    public var symbolName: String {
        if isCharging { return "battery.100.bolt" }
        switch level {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    public init(
        hasBattery: Bool = false,
        level: Int = 100,
        isCharging: Bool = false,
        isPluggedIn: Bool = true,
        timeRemainingMinutes: Int? = nil
    ) {
        self.hasBattery = hasBattery
        self.level = level
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.timeRemainingMinutes = timeRemainingMinutes
    }
}

public struct MemorySnapshot: Equatable, Sendable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }

    public var formatted: String {
        let usedGB = Double(usedBytes) / 1_073_741_824.0
        let totalGB = Double(totalBytes) / 1_073_741_824.0
        return String(format: "%.1f / %.0f GB", usedGB, totalGB)
    }

    public init(usedBytes: UInt64 = 0, totalBytes: UInt64 = 0) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }
}

@MainActor
final class SystemStatsService: ObservableObject {
    static let shared = SystemStatsService()

    @Published private(set) var battery: BatterySnapshot
    @Published private(set) var cpuUsageFraction: Double = 0
    @Published private(set) var memory: MemorySnapshot
    @Published var isChargingHUDActive: Bool = false

    /// Samples taken every `pollInterval` while open.
    static let historyLength = 30
    static let pollInterval: TimeInterval = 5
    public private(set) var cpuHistory: [Double] = []
    public private(set) var memoryHistory: [Double] = []
    public private(set) var networkDownloadHistory: [Double] = []
    public private(set) var networkUploadHistory: [Double] = []
    public private(set) var currentDownloadKBps: Double = 0
    public private(set) var currentUploadKBps: Double = 0
    public private(set) var diskFreeGB: Double = 0
    public private(set) var diskTotalGB: Double = 0
    /// The active connection type ("Wi-Fi", "Ethernet", "Connected"), or
    /// "Offline". The Wi-Fi network name needs Location permission, so it is not read.
    @Published public private(set) var networkName: String = "Offline"
    /// "Apple M2", "Intel Core i7" and so on, read once from sysctl.
    let chipName: String = SystemStatsService.readChipName()

    public var networkHistory: [Double] { networkDownloadHistory }
    public var formattedNetworkThroughput: String { Self.formatRate(currentDownloadKBps) }
    public var formattedUploadThroughput: String { Self.formatRate(currentUploadKBps) }
    public var diskFreeFormatted: String { String(format: "%.1f GB", diskFreeGB) }

    static func formatRate(_ kbps: Double) -> String {
        kbps >= 1024 ? String(format: "%.1f MB/s", kbps / 1024) : String(format: "%.0f KB/s", kbps)
    }

    private var previousNetwork: (counters: NetworkCounters, at: TimeInterval)?
    private var lastWasPluggedIn: Bool?
    private var chargingHUDWorkItem: DispatchWorkItem?
    private var powerObservation: PowerSourceObservation?

    private let customBatteryReader: (() -> BatterySnapshot)?
    private let customCpuReader: (() -> Double)?
    private let customMemoryReader: (() -> MemorySnapshot)?

    init(
        batteryReader: (() -> BatterySnapshot)? = nil,
        cpuReader: (() -> Double)? = nil,
        memoryReader: (() -> MemorySnapshot)? = nil,
        startPolling: Bool = true,
        sampler: (any SystemStatsSampling)? = nil
    ) {
        self.sampler = sampler ?? SamplerState()
        self.customBatteryReader = batteryReader
        self.customCpuReader = cpuReader
        self.customMemoryReader = memoryReader

        let initialBattery = batteryReader?() ?? Self.readRealBattery()
        let initialMem = memoryReader?() ?? MemorySnapshot()
        self.lastWasPluggedIn = initialBattery.isPluggedIn

        _battery = Published(initialValue: initialBattery)
        _memory = Published(initialValue: initialMem)
        _cpuUsageFraction = Published(initialValue: cpuReader?() ?? 0)

        if startPolling {
            start()
        }
    }

    /// Open island: a sample every `pollInterval`. Closed: only the pill's
    /// battery and the background history need it, so far less often.
    static let idlePollInterval: TimeInterval = 60

    /// One reading of the machine, taken off the main thread.
    struct Sample: Sendable {
        var battery: BatterySnapshot
        var memory: MemorySnapshot
        var cpu: Double
        var counters: NetworkCounters
        var disk: (free: Double?, total: Double?)?
        var at: Date
        var sequence: UInt64 = 0
        var monotonicTime: TimeInterval = SystemStatsService.monotonicTime()
    }

    nonisolated private static let clockOrigin = ContinuousClock().now

    /// ContinuousClock includes time asleep; a normal uptime clock can omit it
    /// and inflate the first network rate after a long sleep.
    nonisolated static func monotonicTime() -> TimeInterval {
        let elapsed = clockOrigin.duration(to: ContinuousClock().now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    /// Timer, power and island-open reads share one executor and CPU baseline.
    private actor SamplerState: SystemStatsSampling {
        var previousCpu: host_cpu_load_info?
        var lastDiskRead = Date.distantPast
        var disk: (free: Double?, total: Double?)?
        var sequence: UInt64 = 0
        var networkInterfaceTypesByBSDName: [String: NetworkInterfaceMedium] = [:]
        var networkInterfaceNamesLookedUp: Set<String> = []

        func sample() -> Sample {
            let now = Date()
            if now.timeIntervalSince(lastDiskRead) > 30 {
                lastDiskRead = now
                let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
                disk = (values?.volumeAvailableCapacityForImportantUsage.map { Double($0) / 1_000_000_000 },
                        values?.volumeTotalCapacity.map { Double($0) / 1_000_000_000 })
            }
            let byteCounters = readNetworkByteCounters()
            let interfaceTypes = networkInterfaceTypes(for: byteCounters.activeNames)
            let counters = NetworkCounters(
                received: byteCounters.received,
                sent: byteCounters.sent,
                connection: networkConnectionLabel(activeNames: byteCounters.activeNames, typesByBSDName: interfaceTypes)
            )
            sequence += 1
            return Sample(battery: readRealBattery(), memory: readRealMemory(),
                          cpu: readRealCPU(previous: &previousCpu), counters: counters,
                          disk: disk, at: now, sequence: sequence)
        }

        private func networkInterfaceTypes(for activeNames: [String]) -> [String: NetworkInterfaceMedium] {
            let unseenNames = activeNames.filter {
                networkInterfaceTypesByBSDName[$0] == nil && !networkInterfaceNamesLookedUp.contains($0)
            }
            guard !unseenNames.isEmpty else { return networkInterfaceTypesByBSDName }
            networkInterfaceTypesByBSDName = readNetworkInterfaceTypes()
            networkInterfaceNamesLookedUp.formUnion(unseenNames)
            return networkInterfaceTypesByBSDName
        }
    }

    private var ticker: BackgroundTicker?
    private let sampler: any SystemStatsSampling
    private var customPreviousCpu: host_cpu_load_info?
    private var samplingGeneration = UUID()
    private var lastAppliedSequence: UInt64 = 0

    func start() {
        stop()
        refresh()
        schedulePowerSourceMonitoring()
        guard customCpuReader == nil, customMemoryReader == nil, customBatteryReader == nil else { return }
        let sampler = sampler
        let generation = samplingGeneration
        ticker = BackgroundTicker(
            label: "droppy.stats",
            interval: NotchFocus.isClosed ? Self.idlePollInterval : Self.pollInterval
        ) { [weak self] in
            Task {
                let sample = await sampler.sample()
                await self?.apply(sample, generation: generation)
            }
        }
    }

    func stop() {
        samplingGeneration = UUID()
        ticker?.cancel()
        ticker = nil
        teardownPowerSourceMonitoring()
    }

    /// Snapshot harness only: freeze every host-dependent meter before
    /// offscreen renders. Production starts with the real readers and never
    /// calls this; tests that need host stats inject their own readers.
    func seedForPreview(
        battery: BatterySnapshot = BatterySnapshot(hasBattery: true, level: 52, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 38),
        cpu: Double = 0.12,
        memory: MemorySnapshot = MemorySnapshot(usedBytes: 23_700_000_000, totalBytes: 68_719_476_736),
        networkName: String = "Wi-Fi",
        diskFreeGB: Double = 412.4,
        diskTotalGB: Double = 500.0
    ) {
        stop()
        self.battery = battery
        lastWasPluggedIn = battery.isPluggedIn
        cpuUsageFraction = cpu
        self.memory = memory
        self.networkName = networkName
        self.diskFreeGB = diskFreeGB
        self.diskTotalGB = diskTotalGB
        currentDownloadKBps = 0
        currentUploadKBps = 0
        cpuHistory = Array(repeating: cpu, count: Self.historyLength)
        memoryHistory = Array(repeating: memory.fraction, count: Self.historyLength)
        networkDownloadHistory = Array(repeating: 0, count: Self.historyLength)
        networkUploadHistory = Array(repeating: 0, count: Self.historyLength)
    }

    /// Called when an island opens or closes, to switch cadence.
    func islandOpenChanged(_ isOpen: Bool) {
        ticker?.setInterval(isOpen ? Self.pollInterval : Self.idlePollInterval)
        guard isOpen, ticker != nil else { return }
        refresh()
    }

    /// Production reads run on the sampler actor. Injected test readers stay
    /// synchronous so tests can inspect their resulting state immediately.
    @discardableResult
    func refresh() -> Task<Void, Never>? {
        let custom = customCpuReader != nil || customMemoryReader != nil || customBatteryReader != nil
        if !custom {
            let sampler = sampler
            let generation = samplingGeneration
            return Task { [weak self] in
                let sample = await sampler.sample()
                self?.apply(sample, generation: generation)
            }
        }
        applyBattery(customBatteryReader?() ?? Self.readRealBattery())
        memory = customMemoryReader?() ?? Self.readRealMemory()
        let rawCpu = customCpuReader?() ?? Self.readRealCPU(previous: &customPreviousCpu)
        cpuUsageFraction = min(1.0, max(0.0, rawCpu))
        append(cpuUsageFraction, to: &cpuHistory)
        append(memory.fraction, to: &memoryHistory)
        return nil
    }

    private func applyBattery(_ nextBattery: BatterySnapshot) {
        let prevPlugged = lastWasPluggedIn
        lastWasPluggedIn = nextBattery.isPluggedIn
        if battery != nextBattery { battery = nextBattery }
        if let prevPlugged, !prevPlugged && nextBattery.isPluggedIn {
            triggerChargingHUD()
        }
    }

    private func apply(_ sample: Sample, generation: UUID) {
        guard generation == samplingGeneration, sample.sequence > lastAppliedSequence else { return }
        lastAppliedSequence = sample.sequence
        applyBattery(sample.battery)
        if memory != sample.memory { memory = sample.memory }
        let nextCpu = min(1.0, max(0.0, sample.cpu))
        if cpuUsageFraction != nextCpu { cpuUsageFraction = nextCpu }
        append(nextCpu, to: &cpuHistory)
        append(sample.memory.fraction, to: &memoryHistory)

        let counters = sample.counters
        if let previous = previousNetwork {
            let elapsed = max(0.001, sample.monotonicTime - previous.at)
            let rates = Self.networkRatesKBps(previous: previous.counters, current: counters, elapsed: elapsed)
            currentDownloadKBps = rates.download
            currentUploadKBps = rates.upload
            append(currentDownloadKBps, to: &networkDownloadHistory)
            append(currentUploadKBps, to: &networkUploadHistory)
        }
        previousNetwork = (counters, sample.monotonicTime)
        if networkName != counters.connection { networkName = counters.connection }
        if let disk = sample.disk {
            if let free = disk.free { diskFreeGB = free }
            if let total = disk.total { diskTotalGB = total }
        }
    }

    private func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }

    private func schedulePowerSourceMonitoring() {
        if powerObservation == nil { powerObservation = PowerSourceObservation(self) }
    }

    private func teardownPowerSourceMonitoring() { powerObservation = nil }

    fileprivate func handlePowerChange() { refresh() }

    func triggerChargingHUD(duration: TimeInterval = 3.0) {
        guard SettingsKey.bool(SettingsKey.batteryStatus, default: true) else { return }
        chargingHUDWorkItem?.cancel()
        withAnimation(IslandMotion.hudAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
            isChargingHUDActive = true
        }

        let item = DispatchWorkItem { [weak self] in
            withAnimation(IslandMotion.hudAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
                self?.isChargingHUDActive = false
            }
        }
        chargingHUDWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

}

/// What the power-source callback holds on to.
private final class WeakStatsBox: @unchecked Sendable {
    weak var service: SystemStatsService?
    init(_ service: SystemStatsService) { self.service = service }
}


protocol SystemStatsSampling: Sendable {
    func sample() async -> SystemStatsService.Sample
}

/// Owns both source and callback context. Teardown runs on the source's main
/// run loop, keeping the weak context alive until callbacks are invalidated.
private final class PowerSourceObservation {
    private let source: CFRunLoopSource
    private let box: WeakStatsBox

    @MainActor
    init?(_ service: SystemStatsService) {
        let box = WeakStatsBox(service)
        let context = Unmanaged.passUnretained(box).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ info in
            guard let info else { return }
            let box = Unmanaged<WeakStatsBox>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in box.service?.handlePowerChange() }
        }, context)?.takeRetainedValue() else { return nil }
        self.box = box
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    deinit {
        let source = source
        let box = box
        onMain {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
            withExtendedLifetime(box) {}
        }
    }
}

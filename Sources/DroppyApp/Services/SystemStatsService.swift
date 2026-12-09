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

    /// Samples taken every `pollInterval`; the stats tab draws them as sparklines.
    static let historyLength = 30
    static let pollInterval: TimeInterval = 2
    @Published public private(set) var cpuHistory: [Double] = []
    @Published public private(set) var memoryHistory: [Double] = []
    @Published public private(set) var networkDownloadHistory: [Double] = []
    @Published public private(set) var networkUploadHistory: [Double] = []
    @Published public private(set) var currentDownloadKBps: Double = 0
    @Published public private(set) var currentUploadKBps: Double = 0
    @Published public private(set) var diskFreeGB: Double = 0
    @Published public private(set) var diskTotalGB: Double = 0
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
        cpuUsageFraction = min(1.0, max(0.0, sample.cpu))
        append(cpuUsageFraction, to: &cpuHistory)
        append(memory.fraction, to: &memoryHistory)

        let counters = sample.counters
        if let previous = previousNetwork {
            let elapsed = max(0.001, sample.monotonicTime - previous.at)
            // Counters reset when an interface goes down; treat that as no traffic.
            let down = counters.received >= previous.counters.received ? Double(counters.received - previous.counters.received) : 0
            let up = counters.sent >= previous.counters.sent ? Double(counters.sent - previous.counters.sent) : 0
            currentDownloadKBps = down / 1024 / elapsed
            currentUploadKBps = up / 1024 / elapsed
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

    struct NetworkCounters: Sendable {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var connection = "Offline"
    }

    enum NetworkInterfaceMedium: Sendable, Equatable {
        case ethernet
        case wifi
        case other
    }

    nonisolated static func networkConnectionLabel(
        activeNames: [String],
        typesByBSDName: [String: NetworkInterfaceMedium]
    ) -> String {
        guard !activeNames.isEmpty else { return "Offline" }
        var hasEthernet = false
        var hasWiFi = false
        for name in activeNames {
            switch typesByBSDName[name] {
            case .ethernet: hasEthernet = true
            case .wifi: hasWiFi = true
            case .other, nil: break
            }
        }
        if hasEthernet { return "Ethernet" }
        if hasWiFi { return "Wi-Fi" }
        return "Connected"
    }

    private struct NetworkByteCounters: Sendable {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var activeNames: [String] = []
    }

    /// Byte counters summed over the physical interfaces that are up (en*),
    /// skipping loopback, VPN tunnels and bridges so traffic isn't counted twice.
    nonisolated private static func readNetworkByteCounters() -> NetworkByteCounters {
        var result = NetworkByteCounters()
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            let name = String(cString: entry.ifa_name)
            let flags = Int32(entry.ifa_flags)
            guard name.hasPrefix("en"), flags & IFF_UP != 0, flags & IFF_RUNNING != 0 else { continue }
            result.received &+= UInt64(data.pointee.ifi_ibytes)
            result.sent &+= UInt64(data.pointee.ifi_obytes)
            if data.pointee.ifi_ibytes > 0 || data.pointee.ifi_obytes > 0 { result.activeNames.append(name) }
        }
        return result
    }

    nonisolated private static func readNetworkInterfaceTypes() -> [String: NetworkInterfaceMedium] {
        var result: [String: NetworkInterfaceMedium] = [:]
        let interfaces = SCNetworkInterfaceCopyAll()
        for index in 0..<CFArrayGetCount(interfaces) {
            guard let value = CFArrayGetValueAtIndex(interfaces, index) else { continue }
            let interface = Unmanaged<SCNetworkInterface>.fromOpaque(value).takeUnretainedValue()
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as? String, !bsdName.isEmpty,
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as? String,
                  result[bsdName] == nil else { continue }
            if type == (kSCNetworkInterfaceTypeEthernet as String) {
                result[bsdName] = .ethernet
            } else if type == (kSCNetworkInterfaceTypeIEEE80211 as String) {
                result[bsdName] = .wifi
            } else {
                result[bsdName] = .other
            }
        }
        return result
    }

    private static func readChipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "Mac" }
        let name = String(cString: buffer)
            .replacingOccurrences(of: "(R)", with: "")
            .replacingOccurrences(of: "(TM)", with: "")
            .components(separatedBy: " CPU").first ?? ""
        return name.isEmpty ? "Mac" : name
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

    nonisolated static func readRealBattery() -> BatterySnapshot {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] else {
            return BatterySnapshot(hasBattery: false)
        }

        let current = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
        let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
        let isCharging = desc[kIOPSIsChargingKey as String] as? Bool ?? false
        let powerSourceState = desc[kIOPSPowerSourceStateKey as String] as? String
        let isPluggedIn = powerSourceState == (kIOPSACPowerValue as String)
        // While charging, the useful figure is time to full, not time to empty.
        let timeRemaining = desc[(isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey) as String] as? Int

        let pct = maxCap > 0 ? Int((Double(current) / Double(maxCap) * 100).rounded()) : current
        return BatterySnapshot(
            hasBattery: true,
            level: max(0, min(100, pct)),
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            timeRemainingMinutes: (timeRemaining ?? -1) > 0 ? timeRemaining : nil
        )
    }

    nonisolated private static func readRealMemory() -> MemorySnapshot {
        var pageSize: vm_size_t = 0
        let hostPort = mach_host_self()
        host_page_size(hostPort, &pageSize)

        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var vmStats = vm_statistics64()

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return MemorySnapshot(usedBytes: 0, totalBytes: ProcessInfo.processInfo.physicalMemory)
        }

        let active = UInt64(vmStats.active_count) * UInt64(pageSize)
        let wired = UInt64(vmStats.wire_count) * UInt64(pageSize)
        let compressed = UInt64(vmStats.compressor_page_count) * UInt64(pageSize)
        let used = active + wired + compressed
        let total = ProcessInfo.processInfo.physicalMemory

        return MemorySnapshot(usedBytes: used, totalBytes: total)
    }

    nonisolated private static func readRealCPU(previous: inout host_cpu_load_info?) -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var cpuInfo = host_cpu_load_info()

        let kr = withUnsafeMutablePointer(to: &cpuInfo) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else { return 0 }

        guard let prev = previous else {
            previous = cpuInfo
            return 0
        }

        // The tick counters are 32-bit and wrap after a few weeks of uptime;
        // wrapping subtraction keeps the delta right instead of trapping.
        let userDiff = Double(cpuInfo.cpu_ticks.0 &- prev.cpu_ticks.0)
        let sysDiff  = Double(cpuInfo.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idleDiff = Double(cpuInfo.cpu_ticks.2 &- prev.cpu_ticks.2)
        let niceDiff = Double(cpuInfo.cpu_ticks.3 &- prev.cpu_ticks.3)
        let total = userDiff + sysDiff + idleDiff + niceDiff

        previous = cpuInfo
        guard total > 0 else { return 0 }
        return (userDiff + sysDiff + niceDiff) / total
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

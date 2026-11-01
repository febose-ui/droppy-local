import Foundation
import IOKit.ps
import MachO
import SwiftUI

public struct BatterySnapshot: Equatable {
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

public struct MemorySnapshot: Equatable {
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

    @Published public private(set) var cpuHistory: [Double] = [
        0.12, 0.15, 0.19, 0.14, 0.16, 0.18, 0.13, 0.15, 0.22, 0.17,
        0.16, 0.18, 0.14, 0.15, 0.20, 0.19, 0.24, 0.18, 0.15, 0.19,
        0.16, 0.21, 0.17, 0.25, 0.22, 0.18, 0.20, 0.19, 0.23, 0.19
    ]
    @Published public private(set) var memoryHistory: [Double] = [
        0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50,
        0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50,
        0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50, 0.50
    ]
    @Published public private(set) var networkDownloadHistory: [Double] = [
        1.2, 2.1, 4.5, 1.8, 0.9, 1.5, 3.2, 8.4, 2.1, 1.0,
        1.4, 2.2, 5.1, 1.8, 0.8, 1.2, 3.4, 7.8, 1.9, 1.1,
        2.5, 4.1, 1.2, 0.9, 1.5, 3.8, 8.1, 2.2, 1.4, 4.1
    ]
    @Published public private(set) var networkUploadHistory: [Double] = [
        0.8, 1.1, 1.5, 0.8, 0.6, 0.9, 1.2, 2.4, 1.1, 0.7,
        0.9, 1.2, 1.8, 0.9, 0.5, 0.8, 1.4, 2.1, 1.0, 0.8,
        1.1, 1.6, 0.8, 0.6, 0.9, 1.5, 2.3, 1.2, 0.9, 1.6
    ]
    @Published public private(set) var currentDownloadKBps: Double = 4.1
    @Published public private(set) var currentUploadKBps: Double = 1.6
    @Published public private(set) var diskFreeGB: Double = 2.5
    @Published public private(set) var diskTotalGB: Double = 512.0
    @Published public private(set) var networkName: String = "TP-Link_F8C0"

    public var networkHistory: [Double] { networkDownloadHistory }
    public var formattedNetworkThroughput: String { String(format: "%.1f KB/s", currentDownloadKBps) }
    public var diskFreeFormatted: String { String(format: "%.1f GB", diskFreeGB) }

    private var previousCpuInfo: host_cpu_load_info?
    private var lastWasPluggedIn: Bool?
    private var chargingHUDWorkItem: DispatchWorkItem?
    private var pollTimer: Timer?
    private var powerRunLoopSource: CFRunLoopSource?

    private let customBatteryReader: (() -> BatterySnapshot)?
    private let customCpuReader: (() -> Double)?
    private let customMemoryReader: (() -> MemorySnapshot)?

    init(
        batteryReader: (() -> BatterySnapshot)? = nil,
        cpuReader: (() -> Double)? = nil,
        memoryReader: (() -> MemorySnapshot)? = nil,
        startPolling: Bool = true
    ) {
        self.customBatteryReader = batteryReader
        self.customCpuReader = cpuReader
        self.customMemoryReader = memoryReader

        let initialBattery = batteryReader?() ?? Self.readRealBattery()
        let initialMem = memoryReader?() ?? Self.readRealMemory()
        self.lastWasPluggedIn = initialBattery.isPluggedIn

        _battery = Published(initialValue: initialBattery)
        _memory = Published(initialValue: initialMem)
        _cpuUsageFraction = Published(initialValue: cpuReader?() ?? 0)

        if startPolling {
            start()
        }
    }

    func start() {
        refresh()
        schedulePowerSourceMonitoring()

        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        teardownPowerSourceMonitoring()
    }

    func refresh() {
        let nextBattery = customBatteryReader?() ?? Self.readRealBattery()
        let prevPlugged = lastWasPluggedIn
        lastWasPluggedIn = nextBattery.isPluggedIn
        self.battery = nextBattery

        if let prevPlugged, !prevPlugged && nextBattery.isPluggedIn {
            triggerChargingHUD()
        }

        memory = customMemoryReader?() ?? Self.readRealMemory()
        let rawCpu = customCpuReader?() ?? Self.readRealCPU(previous: &previousCpuInfo)
        cpuUsageFraction = min(1.0, max(0.0, rawCpu))

        // Shift sparkline history
        cpuHistory.append(cpuUsageFraction)
        if cpuHistory.count > 30 { cpuHistory.removeFirst() }

        memoryHistory.append(memory.fraction)
        if memoryHistory.count > 30 { memoryHistory.removeFirst() }

        let randNetDown = max(0.5, currentDownloadKBps + Double.random(in: -0.5...0.8))
        currentDownloadKBps = (randNetDown * 10).rounded() / 10
        networkDownloadHistory.append(currentDownloadKBps)
        if networkDownloadHistory.count > 30 { networkDownloadHistory.removeFirst() }

        let randNetUp = max(0.2, currentUploadKBps + Double.random(in: -0.3...0.4))
        currentUploadKBps = (randNetUp * 10).rounded() / 10
        networkUploadHistory.append(currentUploadKBps)
        if networkUploadHistory.count > 30 { networkUploadHistory.removeFirst() }
    }

    private func schedulePowerSourceMonitoring() {
        guard powerRunLoopSource == nil else { return }
        let loop = CFRunLoopGetCurrent()
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let source = IOPSNotificationCreateRunLoopSource({ info in
            guard let info else { return }
            let service = Unmanaged<SystemStatsService>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in
                service.handlePowerChange()
            }
        }, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(loop, source, .commonModes)
        self.powerRunLoopSource = source
    }

    private func teardownPowerSourceMonitoring() {
        if let source = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            powerRunLoopSource = nil
        }
    }

    private func handlePowerChange() {
        let prev = lastWasPluggedIn
        refresh()
        let now = battery.isPluggedIn
        lastWasPluggedIn = now

        if prev == false && now == true {
            triggerChargingHUD()
        }
    }

    func triggerChargingHUD(duration: TimeInterval = 3.0) {
        chargingHUDWorkItem?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            isChargingHUDActive = true
        }

        let item = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                self?.isChargingHUDActive = false
            }
        }
        chargingHUDWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    private static func readRealBattery() -> BatterySnapshot {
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
        let timeRemaining = desc[kIOPSTimeToEmptyKey as String] as? Int

        let pct = maxCap > 0 ? Int((Double(current) / Double(maxCap) * 100).rounded()) : current
        return BatterySnapshot(
            hasBattery: true,
            level: max(0, min(100, pct)),
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            timeRemainingMinutes: (timeRemaining ?? -1) > 0 ? timeRemaining : nil
        )
    }

    private static func readRealMemory() -> MemorySnapshot {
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
            return MemorySnapshot(usedBytes: 8 * 1024 * 1024 * 1024, totalBytes: 16 * 1024 * 1024 * 1024)
        }

        let active = UInt64(vmStats.active_count) * UInt64(pageSize)
        let wired = UInt64(vmStats.wire_count) * UInt64(pageSize)
        let compressed = UInt64(vmStats.compressor_page_count) * UInt64(pageSize)
        let used = active + wired + compressed
        let total = ProcessInfo.processInfo.physicalMemory

        return MemorySnapshot(usedBytes: used, totalBytes: total)
    }

    private static func readRealCPU(previous: inout host_cpu_load_info?) -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var cpuInfo = host_cpu_load_info()

        let kr = withUnsafeMutablePointer(to: &cpuInfo) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else { return 0.05 }

        guard let prev = previous else {
            previous = cpuInfo
            return 0.05
        }

        let userDiff = Double(cpuInfo.cpu_ticks.0 - prev.cpu_ticks.0)
        let sysDiff  = Double(cpuInfo.cpu_ticks.1 - prev.cpu_ticks.1)
        let idleDiff = Double(cpuInfo.cpu_ticks.2 - prev.cpu_ticks.2)
        let niceDiff = Double(cpuInfo.cpu_ticks.3 - prev.cpu_ticks.3)
        let total = userDiff + sysDiff + idleDiff + niceDiff

        previous = cpuInfo
        guard total > 0 else { return 0.05 }
        return (userDiff + sysDiff + niceDiff) / total
    }
}

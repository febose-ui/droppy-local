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

        self.battery = initialBattery
        self.lastWasPluggedIn = initialBattery.isPluggedIn
        self.memory = initialMem

        if startPolling {
            setupPowerSourceNotification()
            refresh()
            let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
    }

    deinit {
        pollTimer?.invalidate()
        if let powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerRunLoopSource, .commonModes)
        }
    }

    func refresh() {
        let nextBattery = customBatteryReader?() ?? Self.readRealBattery()
        let prevPlugged = lastWasPluggedIn
        lastWasPluggedIn = nextBattery.isPluggedIn
        self.battery = nextBattery

        // Detect AC plug connection: trigger transient Dynamic Island HUD!
        if let prevPlugged, !prevPlugged && nextBattery.isPluggedIn {
            triggerChargingHUD()
        }

        self.cpuUsageFraction = customCpuReader?() ?? readRealCpuUsage()
        self.memory = customMemoryReader?() ?? Self.readRealMemory()

        // Append to history
        cpuHistory.append(self.cpuUsageFraction)
        if cpuHistory.count > 30 { cpuHistory.removeFirst() }

        memoryHistory.append(self.memory.fraction)
        if memoryHistory.count > 30 { memoryHistory.removeFirst() }

        // Read real disk space if possible
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let free = attrs[.systemFreeSize] as? NSNumber,
           let total = attrs[.systemSize] as? NSNumber {
            self.diskFreeGB = max(0.1, Double(free.int64Value) / 1_073_741_824.0)
            self.diskTotalGB = max(1.0, Double(total.int64Value) / 1_073_741_824.0)
        }
    }

    func triggerChargingHUD(duration: TimeInterval = 3.5) {
        chargingHUDWorkItem?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            isChargingHUDActive = true
        }
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                withAnimation(.easeOut(duration: 0.3)) {
                    self?.isChargingHUDActive = false
                }
            }
        }
        chargingHUDWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    // MARK: - Native Darwin/IOKit queries

    private func setupPowerSourceNotification() {
        let runLoopSource = IOPSNotificationCreateRunLoopSource({ _ in
            Task { @MainActor in
                SystemStatsService.shared.refresh()
            }
        }, nil)?.takeRetainedValue()

        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.powerRunLoopSource = runLoopSource
        }
    }

    private static func readRealBattery() -> BatterySnapshot {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty else {
            return BatterySnapshot(hasBattery: false, level: 100, isCharging: false, isPluggedIn: true)
        }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            let isPresent = desc[kIOPSIsPresentKey] as? Bool ?? true
            guard isPresent else { continue }

            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
            let maxCapacity = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let level = maxCapacity > 0 ? Int((Double(current) / Double(maxCapacity) * 100.0).rounded()) : current
            let isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let powerSourceState = desc[kIOPSPowerSourceStateKey] as? String
            let isPluggedIn = powerSourceState == kIOPSACPowerValue || isCharging

            let timeRemaining: Int?
            if isCharging {
                timeRemaining = desc[kIOPSTimeToFullChargeKey] as? Int
            } else {
                timeRemaining = desc[kIOPSTimeToEmptyKey] as? Int
            }
            let validTime = (timeRemaining != nil && timeRemaining! > 0 && timeRemaining! < 1440) ? timeRemaining : nil

            return BatterySnapshot(
                hasBattery: true,
                level: max(0, min(100, level)),
                isCharging: isCharging,
                isPluggedIn: isPluggedIn,
                timeRemainingMinutes: validTime
            )
        }

        return BatterySnapshot(hasBattery: false, level: 100, isCharging: false, isPluggedIn: true)
    }

    private func readRealCpuUsage() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var cpuInfo = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &cpuInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        defer { previousCpuInfo = cpuInfo }

        guard let prev = previousCpuInfo else { return 0 }

        let user = Double(cpuInfo.cpu_ticks.0 - prev.cpu_ticks.0)
        let system = Double(cpuInfo.cpu_ticks.1 - prev.cpu_ticks.1)
        let idle = Double(cpuInfo.cpu_ticks.2 - prev.cpu_ticks.2)
        let nice = Double(cpuInfo.cpu_ticks.3 - prev.cpu_ticks.3)
        let total = user + system + idle + nice
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, (user + system + nice) / total))
    }

    private static func readRealMemory() -> MemorySnapshot {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var vmStats = vm_statistics64()
        let result = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS else {
            return MemorySnapshot(usedBytes: 0, totalBytes: total)
        }
        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(vmStats.active_count) * pageSize
        let wired = UInt64(vmStats.wire_count) * pageSize
        let compressed = UInt64(vmStats.compressor_page_count) * pageSize
        let used = active + wired + compressed
        return MemorySnapshot(usedBytes: used, totalBytes: total)
    }
}

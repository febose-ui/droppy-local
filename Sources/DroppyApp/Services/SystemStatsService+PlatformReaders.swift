import Darwin
import Foundation
import IOKit.ps
import MachO

/// IOKit/Mach/sysctl readers behind `SystemStatsService`. These functions are
/// synchronous platform calls and run on the sampler actor, never as SwiftUI
/// body work; the service file now owns only cadence, ordering and publication.
extension SystemStatsService {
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

    nonisolated static func readRealMemory() -> MemorySnapshot {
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

    nonisolated static func readRealCPU(previous: inout host_cpu_load_info?) -> Double {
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

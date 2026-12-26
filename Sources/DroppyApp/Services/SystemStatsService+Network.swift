import Darwin
import Foundation
import SystemConfiguration

/// Network counter types, label rules and the low-level interface readers used
/// by the stats sampler. Keeping the platform-interface walk out of the state
/// machine file makes the polling/ownership behavior much easier to audit.
extension SystemStatsService {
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


    /// Counter deltas as KB/s. A counter reset (interface down/up) is treated
    /// as no traffic rather than a huge backwards/forwards spike.
    nonisolated static func networkRatesKBps(
        previous: NetworkCounters,
        current: NetworkCounters,
        elapsed: TimeInterval
    ) -> (download: Double, upload: Double) {
        let interval = max(0.001, elapsed)
        let down = current.received >= previous.received ? Double(current.received - previous.received) : 0
        let up = current.sent >= previous.sent ? Double(current.sent - previous.sent) : 0
        return (down / 1024 / interval, up / 1024 / interval)
    }

    struct NetworkByteCounters: Sendable {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var activeNames: [String] = []
    }

    /// Byte counters summed over the physical interfaces that are up (en*),
    /// skipping loopback, VPN tunnels and bridges so traffic isn't counted twice.
    nonisolated static func readNetworkByteCounters() -> NetworkByteCounters {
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

    nonisolated static func readNetworkInterfaceTypes() -> [String: NetworkInterfaceMedium] {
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

    static func readChipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "Mac" }
        let name = String(decoding: buffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
            .replacingOccurrences(of: "(R)", with: "")
            .replacingOccurrences(of: "(TM)", with: "")
            .components(separatedBy: " CPU").first ?? ""
        return name.isEmpty ? "Mac" : name
    }

}

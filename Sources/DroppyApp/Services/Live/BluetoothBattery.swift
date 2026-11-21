import Foundation
import IOKit

/// A paired Bluetooth audio device and its charge, read from public IORegistry
/// properties. No private API and no permission prompt is involved.
struct BluetoothBattery {
    struct Device: Equatable, Sendable {
        let name: String
        let level: Int
    }
}

/// Pure parsing of an IORegistry property dictionary, testable with fixtures
/// that never touch the live I/O registry.
enum BluetoothBatteryParser {
    private static let levelKeys = ["BatteryPercent", "BatteryLevel", "batteryLevel"]
    private static let nameKeys = ["DeviceName", "Name", "IOBluetoothDeviceName"]

    static func level(from properties: [String: Any]) -> Int? {
        for key in levelKeys {
            guard let number = properties[key] as? NSNumber else { continue }
            let value = number.intValue
            if (0...100).contains(value) { return value }
        }
        return nil
    }

    static func name(from properties: [String: Any]) -> String? {
        for key in nameKeys {
            if let value = properties[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    static func device(from properties: [String: Any]) -> BluetoothBattery.Device? {
        guard let level = level(from: properties), let name = name(from: properties) else { return nil }
        return BluetoothBattery.Device(name: name, level: level)
    }
}

enum BluetoothBatteryReader {
    private static let service = "AppleBluetoothDevice"
    private static let keys = ["DeviceName", "Name", "IOBluetoothDeviceName",
                               "BatteryPercent", "BatteryLevel", "batteryLevel"]

    /// Synchronous, caller-off-main read of every paired device that publishes
    /// a charge. Entries without a readable level are skipped, not guessed.
    static func read() -> [BluetoothBattery.Device] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching(service), &iterator) == kIOReturnSuccess else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        var result: [BluetoothBattery.Device] = []
        var object = IOIteratorNext(iterator)
        while object != 0 {
            if let properties = properties(for: object), let device = BluetoothBatteryParser.device(from: properties) {
                result.append(device)
            }
            IOObjectRelease(object)
            object = IOIteratorNext(iterator)
        }
        return result
    }

    private static func properties(for object: io_object_t) -> [String: Any]? {
        var result: [String: Any] = [:]
        for key in keys {
            if let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() {
                result[key] = value
            }
        }
        return result.isEmpty ? nil : result
    }
}

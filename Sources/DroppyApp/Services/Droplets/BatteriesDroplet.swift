import CoreFoundation
import Foundation
import IOKit
import IOKit.ps
import SwiftUI

// MARK: - Part B registry contribution
//
// Part A owns `DropletRegistry` / `DropletCapability`; this namespace is the
// self-contained contribution the lead merges into it. It deliberately names
// only types declared in this file so the part B sources compile on their own.
// The lead maps `DropletsParityB.Capability` onto `DropletCapability` and maps
// `view` onto the matching SwiftUI view in the droplet host.

enum DropletsParityB {
    /// The five droplets this part implements. `id` is stable; `storeName` is
    /// the exact `DropletCatalog` row the lead connects it to.
    struct Capability: Equatable, Sendable {
        let id: String
        let storeName: String
        let title: String
        let symbol: String
        let summary: String
        /// Plain explanation shown when the owner switches the droplet on.
        /// `nil` means the droplet needs no permission at all.
        let permissionRequirement: String?
        let isAvailableOnThisMac: Bool
        let settingsKey: String?
        let view: ViewKind

        enum ViewKind: String, Sendable, Hashable, Equatable {
            case batteries, teleprompter, textCapture, obsidian, cleaner
        }
    }

    static let registryContribution: [Capability] = [
        Capability(
            id: "batteries",
            storeName: "Batteries",
            title: L10n.s("Batteries"),
            symbol: "battery.75percent",
            summary: L10n.s("This Mac's battery and the charge reported by paired Bluetooth accessories. System power readings are public; nothing is paired or changed here."),
            permissionRequirement: nil,
            isAvailableOnThisMac: true,
            settingsKey: BatteriesDroplet.enabledKey,
            view: .batteries
        ),
        Capability(
            id: "teleprompter",
            storeName: "Teleprompter",
            title: L10n.s("Teleprompter"),
            symbol: "text.alignleft",
            summary: L10n.s("Paste a script or open a plain text file and scroll it at a chosen words-per-minute rate. Play, pause and reset stay local."),
            permissionRequirement: nil,
            isAvailableOnThisMac: true,
            settingsKey: TeleprompterDroplet.enabledKey,
            view: .teleprompter
        ),
        Capability(
            id: "textCapture",
            storeName: "Element Capture",
            title: L10n.s("Element Capture"),
            symbol: "viewfinder",
            summary: L10n.s("Recognise text in a dropped image, a PDF, or a screen capture using Apple's on-device Vision recogniser. Nothing is uploaded."),
            permissionRequirement: L10n.s("Screen Recording is asked for only when you tap Capture screen, and only so this app can read the pixels. Dropping an image or a PDF needs no permission."),
            isAvailableOnThisMac: true,
            settingsKey: TextCaptureDroplet.enabledKey,
            view: .textCapture
        ),
        Capability(
            id: "obsidian",
            storeName: "Obsidian",
            title: L10n.s("Obsidian"),
            symbol: "diamond.fill",
            summary: L10n.s("Pick a vault folder once, read its markdown notes and append a line to a chosen note. Reads and writes are confined to that folder."),
            permissionRequirement: nil,
            isAvailableOnThisMac: true,
            settingsKey: ObsidianDroplet.enabledKey,
            view: .obsidian
        ),
        Capability(
            id: "cleaner",
            storeName: "Cleaner",
            title: L10n.s("Cleaner"),
            symbol: "trash",
            summary: L10n.s("See the size of this app's own caches, protected copies and the Trash, then remove only what you confirm. No system files or other apps' data are touched."),
            permissionRequirement: nil,
            isAvailableOnThisMac: true,
            settingsKey: CleanerDroplet.enabledKey,
            view: .cleaner
        ),
    ]

    @MainActor static func startAll() {
        // Batteries only exists on its settings pane; its 20-second refresh is
        // armed by the pane's visibility below, not for the whole app lifetime.
        if TeleprompterDroplet.isEnabled { TeleprompterDroplet.shared.start() }
        if TextCaptureDroplet.isEnabled { TextCaptureDroplet.shared.start() }
        if ObsidianDroplet.isEnabled { ObsidianDroplet.shared.start() }
        if CleanerDroplet.isEnabled { CleanerDroplet.shared.start() }
    }

    @MainActor static func stopAll() {
        BatteriesDroplet.shared.stop()
        TeleprompterDroplet.shared.stop()
        TextCaptureDroplet.shared.stop()
        ObsidianDroplet.shared.stop()
        CleanerDroplet.shared.stop()
    }

    @MainActor static func settingsChanged() {
        BatteriesDroplet.shared.settingsChanged()
        TeleprompterDroplet.shared.settingsChanged()
        TextCaptureDroplet.shared.settingsChanged()
        ObsidianDroplet.shared.settingsChanged()
        CleanerDroplet.shared.settingsChanged()
    }
}

// MARK: - Model

/// One reported battery. `level` is `nil` when a device is known but does not
/// publish a percentage, so the view can say "not reported" instead of inventing
/// a number.
struct BatteryDevice: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable, Hashable, Equatable { case mac, bluetooth }

    let id: String
    let name: String
    let level: Int?
    let isCharging: Bool
    let kind: Kind

    var levelDescription: String {
        guard let level else { return L10n.s("Not reported") }
        return isCharging ? L10n.f("%lld%% · Charging", level) : "\(level)%"
    }

    var symbolName: String {
        guard let level else { return "battery.0" }
        if isCharging { return "battery.100.bolt" }
        switch level {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// The public IOKit power-source and registry key names, written out as plain
/// strings so pure parsing tests need no IOKit import and fixtures stay readable.
enum BatteryKeys {
    static let current = "Current Capacity"
    static let max = "Max Capacity"
    static let charging = "Is Charging"
    static let name = "Name"
    static let percent = "BatteryPercent"
    static let alternatePercent = "BatteryLevel"
    static let deviceName = "DeviceName"
    static let product = "Product"
    static let address = "Address"
}

@MainActor
final class BatteriesDroplet: ObservableObject {
    static let shared = BatteriesDroplet()
    nonisolated static let enabledKey = "settings.droplet.batteries"

    @Published private(set) var devices: [BatteryDevice] = []
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false

    /// Whether the 20-second poll is armed. Exposed (read-only) so a test can
    /// prove `start()` never schedules one while the droplet is off.
    private(set) var hasScheduledTimer = false
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var uiVisible = false
    let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }
    /// This instance's own switch — the shared service reads `.droppy`.
    var isEnabledHere: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? false }

    /// The pane owns the poll. It never runs while the droplet is off, and an
    /// enabled droplet no longer keeps sampling after its UI disappears.
    func setUIVisible(_ visible: Bool) {
        uiVisible = visible
        if visible { start() } else { stop() }
    }

    func start() {
        stop()
        uiVisible = true
        guard isEnabledHere else { return }
        let fresh = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            onMain { self?.refresh() }
        }
        RunLoop.main.add(fresh, forMode: .common)
        RuntimeTimerRegistry.shared.track(fresh, label: "timer.droplet.batteries")
        timer = fresh
        hasScheduledTimer = true
        refresh()
    }

    func stop() {
        uiVisible = false
        timer?.invalidate()
        timer = nil
        hasScheduledTimer = false
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }

    func settingsChanged() {
        guard uiVisible else { return }
        if isEnabledHere { start() } else { stop() }
    }

    func refresh() {
        guard isEnabledHere else { return }
        refreshTask?.cancel()
        isRefreshing = true
        refreshTask = Task { @MainActor in
            let found = await StructuredOffMain.immediate(priority: .utility) { Self.readDevices() }
            guard !Task.isCancelled else { return }
            self.devices = found
            self.lastUpdated = Date()
            self.isRefreshing = false
        }
    }

    // MARK: Pure parsing

    /// Parses one IOPS power-source description. Fixture dictionaries in tests
    /// use these same public key strings, so the mapping is verified without
    /// touching the real power source.
    nonisolated static func parsePowerSource(
        _ description: [String: Any],
        name: String = L10n.s("This Mac")
    ) -> BatteryDevice? {
        guard let current = integer(description[BatteryKeys.current]),
              let maximum = integer(description[BatteryKeys.max]),
              maximum > 0 else { return nil }
        let clamped = min(maximum, max(0, current))
        let level = Int(Double(clamped) * 100.0 / Double(maximum))
        let charging = boolean(description[BatteryKeys.charging])
        let resolvedName = string(description[BatteryKeys.name]) ?? name
        return BatteryDevice(id: "mac", name: resolvedName, level: level, isCharging: charging, kind: .mac)
    }

    /// Parses IORegistry property dictionaries for paired Bluetooth accessories.
    /// Entries without a percentage are skipped; duplicates (same address or
    /// name) collapse, and results sort by name so the list is deterministic.
    nonisolated static func parseRegistryEntries(_ entries: [[String: Any]]) -> [BatteryDevice] {
        var seen = Set<String>()
        var result: [BatteryDevice] = []
        for entry in entries {
            guard let raw = entry[BatteryKeys.percent] ?? entry[BatteryKeys.alternatePercent],
                  let value = integer(raw) else { continue }
            let level = min(100, max(0, value))
            let name = string(entry[BatteryKeys.deviceName])
                ?? string(entry[BatteryKeys.product])
                ?? string(entry[BatteryKeys.name])
                ?? L10n.s("Bluetooth device")
            let address = string(entry[BatteryKeys.address]) ?? name
            let id = "bt-\(address)"
            guard seen.insert(id).inserted else { continue }
            let charging = boolean(entry[BatteryKeys.charging])
            result.append(BatteryDevice(id: id, name: name, level: level, isCharging: charging, kind: .bluetooth))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Live reads (public IOKit only)

    nonisolated private static func readDevices() -> [BatteryDevice] {
        var result: [BatteryDevice] = []
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                        .takeUnretainedValue() as? [String: Any],
                      let device = parsePowerSource(description) else { continue }
                if !result.contains(where: { $0.id == device.id }) { result.append(device) }
            }
        }
        let bluetooth = parseRegistryEntries(readBluetoothRegistryProperties())
        for device in bluetooth where !result.contains(where: { $0.id == device.id }) {
            result.append(device)
        }
        return result
    }

    /// Walks a short allow-list of Bluetooth HID service classes and returns
    /// their interesting properties. No private API and no pairing is performed.
    nonisolated private static func readBluetoothRegistryProperties() -> [[String: Any]] {
        let classes = [
            "AppleBluetoothHIDKeyboard", "AppleBluetoothHIDMouse",
            "AppleBluetoothHIDTrackpad", "IOBluetoothHIDDevice", "AppleBluetoothDevice",
        ]
        let valueKeys = [
            BatteryKeys.percent, BatteryKeys.alternatePercent, BatteryKeys.deviceName,
            BatteryKeys.product, BatteryKeys.name, BatteryKeys.address, BatteryKeys.charging,
        ]
        var result: [[String: Any]] = []
        for className in classes {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == kIOReturnSuccess else { continue }
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                let current = entry
                entry = IOIteratorNext(iterator)
                var properties: [String: Any] = [:]
                for key in valueKeys {
                    if let value = registryValue(current, key) { properties[key] = value }
                }
                if !properties.isEmpty { result.append(properties) }
                IOObjectRelease(current)
            }
            IOObjectRelease(iterator)
        }
        return result
    }

    nonisolated private static func registryValue(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        guard let raw = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0) else { return nil }
        return raw.takeRetainedValue()
    }

    // MARK: Fixture-friendly scalar helpers

    nonisolated private static func integer(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let double = number.doubleValue
            guard double.isFinite else { return nil }
            let rounded = double.rounded()
            guard rounded >= Double(Int.min), rounded < Double(Int.max) else { return nil }
            return Int(rounded)
        case let int as Int: return int
        case let double as Double where double.isFinite:
            let rounded = double.rounded()
            guard rounded >= Double(Int.min), rounded < Double(Int.max) else { return nil }
            return Int(rounded)
        case let string as String: return Int(string.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    nonisolated private static func boolean(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber: return number.boolValue
        case let bool as Bool: return bool
        case let int as Int: return int != 0
        case let string as String: return string == "true" || string == "YES" || string == "1"
        default: return false
        }
    }

    nonisolated private static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

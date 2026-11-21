import CoreAudio
import Foundation

/// Pure helpers for the output picker. Kept apart from the Core Audio calls so
/// filtering and display can be tested without touching the machine's hardware.
enum OutputDeviceSupport {
    /// Devices worth listing: a real name, a unique id, in a stable order. The
    /// current device is moved to the front so it is always visible, with every
    /// other device keeping its system order behind it.
    static func filtered(_ devices: [AudioOutput.Device], currentID: AudioDeviceID?) -> [AudioOutput.Device] {
        var seen = Set<AudioDeviceID>()
        let cleaned = devices.filter { device in
            !device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && seen.insert(device.id).inserted
        }
        guard let currentID, let current = cleaned.first(where: { $0.id == currentID }) else { return cleaned }
        return [current] + cleaned.filter { $0.id != currentID }
    }

    /// The name to draw, with stray whitespace trimmed.
    static func displayName(_ device: AudioOutput.Device) -> String {
        device.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

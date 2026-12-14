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


    /// One device row's height. Rows grow with the same capped type scale the
    /// floating windows use, so accessibility text is not squeezed into a
    /// fixed 28pt strip.
    static func rowHeight(scale: CGFloat) -> CGFloat {
        28 * min(max(scale, 1), 1.3)
    }

    /// Height the scrollable device list needs for its rows, capped to the
    /// same five-and-a-half rows at every type size. Without an exact height a
    /// ScrollView is greedy and the picker fills the island with empty space.
    static func listHeight(forCount count: Int, scale: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let row = rowHeight(scale: scale)
        let spacing = DroppyUI.Space.xs
        let natural = CGFloat(count) * row + CGFloat(count - 1) * spacing
        let cap = 176 * (row / 28)
        return min(natural, cap)
    }

    /// The name to draw, with stray whitespace trimmed.
    static func displayName(_ device: AudioOutput.Device) -> String {
        device.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

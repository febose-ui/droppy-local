import Foundation

/// Raw `settings.*` keys for the Live Activities added in this lane.
/// Defined here rather than in `SettingsModel.swift` so the keys travel with
/// the readers that use them. The long-standing alerts keep their old default
/// (on); every new reader is opt-in so enabling it is a deliberate act.
enum LiveActivityKeys {
    static let downloads = "downloads"
    static let bluetoothBattery = "bluetoothBattery"
    static let screenRecording = "screenRecording"
    static let wifiName = "wifiName"
    static let keyboardBrightness = "keyboardBrightness"
    static let brightness = "brightness"

    /// `post(_:)` takes the short name and adds this prefix, matching the
    /// `SToggleRow` convention in the Live Activities Settings pane.
    static func full(_ key: String) -> String { "settings.live.\(key)" }

    static let defaultOff: Set<String> = [downloads, bluetoothBattery, screenRecording, wifiName]
}

/// Gate used by `LiveActivityCenter.post`. Injected defaults let tests prove
/// that a switched-off key posts nothing without touching the owner's domain.
enum LiveActivitySettings {
    static func enabled(_ key: String, defaults: UserDefaults = .droppy) -> Bool {
        defaults.object(forKey: LiveActivityKeys.full(key)) as? Bool
            ?? !LiveActivityKeys.defaultOff.contains(key)
    }
}

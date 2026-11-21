import Foundation

/// macOS exposes no public API for reading the keyboard backlight. This
/// reader exists so the Settings row can state the limit plainly instead of
/// offering a switch that would drive nothing. Nothing is sampled at launch.
enum KeyboardBrightnessReader {
    static let supported = false
    static let unsupportedText = "Coming later — macOS does not expose keyboard backlight brightness publicly"

    static func level() -> Double? { nil }
}

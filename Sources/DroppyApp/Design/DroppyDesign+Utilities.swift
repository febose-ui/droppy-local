import AppKit
import CoreText
import SwiftUI

// MARK: - Colour utilities, artwork loading and haptics

enum WCAGContrast {
    static func compositedWhite(alpha: Double, over background: UInt32) -> (red: Double, green: Double, blue: Double) {
        let back = rgb(background)
        return (
            alpha + (1 - alpha) * back.red,
            alpha + (1 - alpha) * back.green,
            alpha + (1 - alpha) * back.blue
        )
    }

    static func compositedBlack(alpha: Double, over background: UInt32) -> (red: Double, green: Double, blue: Double) {
        let back = rgb(background)
        return ((1 - alpha) * back.red, (1 - alpha) * back.green, (1 - alpha) * back.blue)
    }

    static func ratio(foreground: (red: Double, green: Double, blue: Double), background: UInt32) -> Double {
        let fg = luminance(foreground)
        let bg = luminance(rgb(background))
        return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
    }

    static func rgb(_ hex: UInt32) -> (red: Double, green: Double, blue: Double) {
        (
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255
        )
    }

    static func luminance(_ color: (red: Double, green: Double, blue: Double)) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
    }
}


extension Color {
    public init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    public init(hex: Int) {
        self.init(hex: UInt32(max(0, hex)))
    }

    public init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 8:
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        default:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}


extension NSImage {
    /// Coarse average colour, used to tint the island glass with album art.
    var droppyAverageColor: NSColor {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return NSColor(srgbRed: 0.07, green: 0.08, blue: 0.4, alpha: 1)
        }
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSColor(srgbRed: 0.07, green: 0.08, blue: 0.4, alpha: 1)
        }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var red = 0.0, green = 0.0, blue = 0.0, count = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            red += Double(pixels[index])
            green += Double(pixels[index + 1])
            blue += Double(pixels[index + 2])
            count += 1
        }
        guard count > 0 else { return .black }
        return NSColor(
            srgbRed: red / count / 255,
            green: green / count / 255,
            blue: blue / count / 255,
            alpha: 1
        )
    }
}


// MARK: - Droplet artwork
//
// The bundled Droppy icon is shared by the intro, Settings and snapshots.
// `resourceURL` also resolves the bundled fonts when running from source.

enum DropletArtwork {
    private static let cache = NSCache<NSString, NSImage>()

    static var appIcon: NSImage? {
        if let cached = cache.object(forKey: "droppy" as NSString) { return cached }
        guard let url = resourceURL(named: "droppy-512", extension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: "droppy" as NSString)
        return image
    }

    static func resourceURL(named: String, extension ext: String, subdirectory: String = "DropletIcons") -> URL? {
        let fileManager = FileManager.default
        var candidates: [URL] = []

        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("\(subdirectory)/\(named).\(ext)"))
            candidates.append(resources.appendingPathComponent("\(named).\(ext)"))
        }

        // SwiftPM keeps resources in a sibling bundle next to the executable.
        let executableDirectory = Bundle.main.bundleURL.resolvingSymlinksInPath()
        for base in [executableDirectory, executableDirectory.deletingLastPathComponent()] {
            for bundleName in ["DroppyApp_DroppyApp.bundle", "DroppyApp.bundle"] {
                let bundleURL = base.appendingPathComponent(bundleName)
                candidates.append(bundleURL.appendingPathComponent("\(subdirectory)/\(named).\(ext)"))
                candidates.append(bundleURL.appendingPathComponent("Contents/Resources/\(subdirectory)/\(named).\(ext)"))
            }
            candidates.append(base.appendingPathComponent("\(subdirectory)/\(named).\(ext)"))
        }

        // Running from source without a bundle at all.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/\(subdirectory)/\(named).\(ext)")
        candidates.append(source)

        for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        return nil
    }
}


extension NSColor {
    convenience init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((number >> 16) & 0xFF) / 255,
            green: CGFloat((number >> 8) & 0xFF) / 255,
            blue: CGFloat(number & 0xFF) / 255,
            alpha: 1
        )
    }
}


// MARK: - Haptics

/// Trackpad taps, all gated by the Haptic feedback setting. The island's open
/// tick stays `.generic`; a file landing uses `.alignment` — a catch, not a pop.
enum DroppyHaptics {
    /// A file just landed on a drop surface (Clips, the island, a basket).
    static func drop() {
        perform(.alignment)
    }

    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern,
                        in defaults: UserDefaults = .droppy) {
        guard shouldPerform(in: defaults) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// Pure gate so the setting's effect is pinned without a trackpad.
    static func shouldPerform(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.hapticFeedback) as? Bool ?? true
    }
}

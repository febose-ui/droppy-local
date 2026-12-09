import AppKit
import CoreText
import SwiftUI

// MARK: - Type tokens
//
// The site's own faces. Inter for interface text, Inter Tight for titles and
// figures, on a short scale so sizes don't drift. Anything requested below the
// scale snaps up; nothing renders under 9.5pt.

extension DroppyUI {
    // Type: the site's own faces. Inter for interface text, Inter Tight for
    // titles and figures, on a short scale so sizes don't drift. Anything
    // requested below the scale snaps up; nothing renders under 9.5pt.
    enum TextSize {
        static let caption: CGFloat = 9.5
        static let body: CGFloat = 11
        static let emphasis: CGFloat = 12.5
        static let title: CGFloat = 15
    }

    static func snappedTextSize(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<9: TextSize.caption
        case ..<10.75: size <= 9.5 ? TextSize.caption : TextSize.body
        case ..<12: TextSize.body
        case ..<13.5: TextSize.emphasis
        default: max(size, TextSize.title)
        }
    }


    static func captionFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.caption, weight)
    }

    static func bodyFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.body, weight)
    }

    static func emphasisFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.emphasis, weight)
    }

    static func titleFont(_ weight: Font.Weight = .semibold) -> Font {
        font(TextSize.title, weight)
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false) -> Font {
        let snapped = snappedTextSize(size)
        guard size < 13.5 else { return display(snapped, weight) }
        return DroppyFonts.font(.inter, size: snapped, weight: weight)
    }

    /// Monospaced values still follow the same size floor and scale; only the
    /// design differs, because Inter has no monospaced interface cut.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: snappedTextSize(size), weight: weight, design: .monospaced)
    }

    /// Titles: Inter Tight, like `.section-heading` on the site.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        DroppyFonts.font(.interTight, size: size, weight: weight)
    }

    /// Clocks, counts and times: Inter Tight with tabular figures so digits
    /// don't jitter as they change.
    static func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        DroppyFonts.font(size >= 13.5 ? .interTight : .inter, size: max(size, TextSize.caption), weight: weight)
            .monospacedDigit()
    }
}

/// Inter and Inter Tight, bundled from getdroppy.app and registered for this
/// process at launch. Falls back to the system font if they can't load.
enum DroppyFonts {
    enum Family: String, CaseIterable {
        case inter = "Inter"
        case interTight = "Inter Tight"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Font] = [:]
    nonisolated(unsafe) private static var registered = false

    static func register() {
        lock.lock(); defer { lock.unlock() }
        guard !registered else { return }
        registered = true
        for file in ["inter-latin", "inter-tight-latin"] {
            guard let url = DropletArtwork.resourceURL(named: file, extension: "ttf", subdirectory: "Fonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func prewarmRegistration() {
        DispatchQueue.global(qos: .userInitiated).async {
            register()
            prewarmRendering()
        }
    }

    /// Drawing representative glyphs makes Core Text open the font registry
    /// and query font metadata. On this Mac those first queries cost
    /// milliseconds inside the first SwiftUI text backing-store draw; doing a
    /// tiny draw here keeps that one-time work off the launch run loop.
    static func prewarmRendering() {
        register()
        var pixels = [UInt8](repeating: 0, count: 160 * 32 * 4)
        guard let context = CGContext(
            data: &pixels,
            width: 160,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 160 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        let wght = 0x7767_6874 // 'wght'
        for family in Family.allCases {
            for axis in [600.0] {
                for size in [11.0] as [CGFloat] {
                    let attributes: [CFString: Any] = [
                        kCTFontFamilyNameAttribute: family.rawValue,
                        kCTFontVariationAttribute: [NSNumber(value: wght): NSNumber(value: axis)],
                    ]
                    let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
                    let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
                    let string = CFAttributedStringCreate(
                        nil,
                        "09:41 Agile island" as CFString,
                        [kCTFontAttributeName: font] as CFDictionary
                    )
                    guard let string else { continue }
                    let line = CTLineCreateWithAttributedString(string)
                    context.saveGState()
                    context.textPosition = .zero
                    CTLineDraw(line, context)
                    context.restoreGState()
                }
            }
        }
    }

    static func font(_ family: Family, size: CGFloat, weight: Font.Weight) -> Font {
        register()
        let key = "\(family.rawValue)|\(size)|\(axisValue(weight))"
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[key] { return cached }
        // Variable fonts: set the weight axis directly; asking for a named
        // style would only ever find the default instance.
        let wght = 0x7767_6874 // 'wght'
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family.rawValue,
            .variation: [NSNumber(value: wght): NSNumber(value: axisValue(weight))],
        ])
        let font: Font
        if let nsFont = NSFont(descriptor: descriptor, size: size), nsFont.familyName == family.rawValue {
            font = Font(nsFont)
        } else {
            font = .system(size: size, weight: weight)
        }
        cache[key] = font
        return font
    }

    private static func axisValue(_ weight: Font.Weight) -> Double {
        switch weight {
        case .ultraLight: 200
        case .thin: 250
        case .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }
}


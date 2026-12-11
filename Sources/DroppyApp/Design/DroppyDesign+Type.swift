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

    /// Dynamic Type response, as a multiplier on the point size. The island
    /// is fixed-geometry, so the response is gentler than iOS body scaling —
    /// roughly 60% of the platform delta, so accessibility sizes remain
    /// readable inside rows that cannot grow. Production macOS reads `.large`
    /// (1.0) unless the embedding context overrides it; the snapshot matrix
    /// injects accessibility3 to exercise the path. Set from the island and
    /// Settings roots via `DroppyUI.updateTypeScale(_:)`.
    nonisolated(unsafe) static var typeScale: CGFloat = 1.0

    static func typeScale(for category: DynamicTypeSize?) -> CGFloat {
        switch category {
        case nil, .large: 1.0
        case .xLarge: 1.07
        case .xxLarge: 1.14
        case .xxxLarge: 1.21
        case .accessibility1: 1.30
        case .accessibility2: 1.38
        case .accessibility3: 1.47
        case .accessibility4: 1.55
        case .accessibility5: 1.64
        default: 1.0
        }
    }

    @MainActor
    static func updateTypeScale(_ category: DynamicTypeSize) {
        typeScale = typeScale(for: category)
    }

    /// True from the first larger Dynamic Type step on (xLarge and up): the
    /// point where a secondary line may take a second row and a secondary hint
    /// (such as a menu chevron) makes room for the primary value.
    static func isLargeType(scale: CGFloat = typeScale) -> Bool {
        scale >= 1.2
    }

    /// Floating windows that grow with Dynamic Type cap at 1.5× the reference
    /// size, so an accessibility size can never make them take over the screen.
    static func windowScale(_ scale: CGFloat = typeScale) -> CGFloat {
        min(max(scale, 1), 1.5)
    }

    static func scaled(_ size: CGFloat) -> CGFloat {
        size * typeScale
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false) -> Font {
        // Snap to the design scale first (so token sizes never drift), then
        // apply the Dynamic Type multiplier — snapping after scaling would
        // quantize small steps away. The family boundary is a design
        // decision, so it compares the unscaled size.
        let snapped = snappedTextSize(size) * typeScale
        guard size < 13.5 else { return displayUnscaled(snapped, weight) }
        return DroppyFonts.font(.inter, size: snapped, weight: weight)
    }

    /// Monospaced values still follow the same size floor and scale; only the
    /// design differs, because Inter has no monospaced interface cut.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: snappedTextSize(size) * typeScale, weight: weight, design: .monospaced)
    }

    /// Titles: Inter Tight, like `.section-heading` on the site.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        displayUnscaled(scaled(size), weight)
    }

    private static func displayUnscaled(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        DroppyFonts.font(.interTight, size: size, weight: weight)
    }

    /// Clocks, counts and times: Inter Tight with tabular figures so digits
    /// don't jitter as they change.
    static func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        return DroppyFonts.font(size >= 13.5 ? .interTight : .inter, size: max(size * typeScale, TextSize.caption), weight: weight)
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
    nonisolated(unsafe) private static var nsCache: [String: NSFont] = [:]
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
        let font = Font(nsFontLocked(family, size: size, weight: weight))
        cache[key] = font
        return font
    }

    /// AppKit controls that draw their own label (the lightweight Settings
    /// checkbox) need the same variable Inter instance as SwiftUI text.
    static func nsFont(_ family: Family, size: CGFloat, weight: Font.Weight) -> NSFont {
        register()
        let key = "\(family.rawValue)|\(size)|\(axisValue(weight))"
        lock.lock(); defer { lock.unlock() }
        if let cached = nsCache[key] { return cached }
        let font = nsFontLocked(family, size: size, weight: weight)
        nsCache[key] = font
        return font
    }

    /// The lock is already held here; `register()` must not be re-entered.
    private static func nsFontLocked(_ family: Family, size: CGFloat, weight: Font.Weight) -> NSFont {
        // Variable fonts: set the weight axis directly; asking for a named
        // style would only ever find the default instance.
        let wght = 0x7767_6874 // 'wght'
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family.rawValue,
            .variation: [NSNumber(value: wght): NSNumber(value: axisValue(weight))],
        ])
        if let font = NSFont(descriptor: descriptor, size: size), font.familyName == family.rawValue {
            return font
        }
        return .systemFont(ofSize: size)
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


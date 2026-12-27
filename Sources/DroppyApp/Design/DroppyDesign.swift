import AppKit
import CoreText
import os
import SwiftUI

// MARK: - Tokens
//
// Everything here is pulled from getdroppy.app: the electric blue (#1219ED),
// the near-black glass surfaces, tight tracking, 18–22pt continuous corners and
// white-on-black type. The app should feel like the marketing site stood up.

enum DroppyUI {
    // Brand
    static let blue = Color(hex: "#1219ED")
    static let blueDeep = Color(hex: "#0A0C8F")
    static let accent = Color(hex: "#6E7BF2")
    static let pink = Color(hex: "#FF2D92")
    static let mint = Color(hex: "#32D74B")
    static let amber = Color(hex: "#FF9F0A")
    /// Focus timer's rest phase; kept apart from the (green) default accent.
    static let restHex = "#64D2FF"
    static let rest = Color(hex: restHex)
    /// Tests and exams: one consistent red so they stand out from homework.
    static let test = Color(hex: "#FF6B6B")

    // Surfaces
    static let windowRGB: UInt32 = 0x08080B
    static let window = Color(hex: windowRGB)
    static let panel = Color(hex: "#101015")
    /// Cards sit a little proud of the black island. Lifted from 0.045/0.075
    /// so rows read as separate panes without changing any layout.
    static let card = Color.white.opacity(0.065)
    static let cardRaised = Color.white.opacity(0.105)
    static let cardSunken = Color.black.opacity(0.35)
    static var stroke: Color { Color.white.opacity(increasedContrast ? 0.42 : 0.12) }
    static var strokeStrong: Color { Color.white.opacity(increasedContrast ? 0.6 : 0.2) }

    // Type
    static var text: Color { Color.white.opacity(increasedContrast ? 1.0 : textOpacity) }
    static var textSecondary: Color { Color.white.opacity(increasedContrast ? 0.85 : textSecondaryOpacity) }
    static var textTertiary: Color { Color.white.opacity(increasedContrast ? 0.78 : textTertiaryOpacity) }

    // Radii
    static let rWindow: CGFloat = 20
    static let rPanel: CGFloat = 22
    static let rCard: CGFloat = 18
    static let rTile: CGFloat = 14
    static let rSmall: CGFloat = 10

    /// Spacing: four steps, so gaps inside cards and between them stay in rhythm.
    enum Space {
        /// Between an icon and its label, or two lines of one block.
        static let xs: CGFloat = 4
        /// Between items in a row or rows in a list.
        static let s: CGFloat = 6
        /// Inside a card, and between a card's sections.
        static let m: CGFloat = 10
        /// Between cards and page sections.
        static let l: CGFloat = 14
    }

    // Type: the site's own faces. Inter for interface text, Inter Tight for
    // titles and figures, on a short scale so sizes don't drift. Anything
    // requested below the scale snaps up; nothing renders under 9.5pt.
    enum TextSize {
        static let caption: CGFloat = 9.5
        static let body: CGFloat = 11
        static let emphasis: CGFloat = 12.5
        static let title: CGFloat = 15
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false) -> Font {
        // Snap to the design scale first (so token sizes never drift), then
        // apply the Dynamic Type multiplier — snapping after scaling would
        // quantize small steps away. The family boundary is a design decision,
        // so it compares the unscaled size.
        let snapped = snappedTextSize(size) * typeScale
        if rounded { return .system(size: snapped, weight: weight, design: .rounded) }
        guard size < 13.5 else {
            return DroppyFonts.font(.interTight, size: snapped, weight: weight)
        }
        return DroppyFonts.font(.inter, size: snapped, weight: weight)
    }

    /// Titles: Inter Tight, like `.section-heading` on the site.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        DroppyFonts.font(.interTight, size: scaled(size), weight: weight)
    }

    /// Clocks, counts and times: Inter Tight with tabular figures so digits
    /// don't jitter as they change.
    static func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        DroppyFonts.font(size >= 13.5 ? .interTight : .inter, size: max(size * typeScale, TextSize.caption), weight: weight)
            .monospacedDigit()
    }
}

/// Inter and Inter Tight, bundled from getdroppy.app and registered for this
/// process at launch. Falls back to the system font if they can't load.
enum DroppyFonts {
    enum Family: String, CaseIterable, Hashable, Sendable {
        case inter = "Inter"
        case interTight = "Inter Tight"
    }

    private struct FontKey: Hashable, Sendable {
        let family: Family
        let sizeBits: UInt64
        let axis: Int

        init(family: Family, size: CGFloat, axis: Int) {
            self.family = family
            let normalized = size == 0 ? 0.0 : Double(size)
            self.sizeBits = normalized.bitPattern
            self.axis = axis
        }
    }

    private struct State: Sendable {
        var registered = false
        var cache = BoundedCache<FontKey, Font>(maximumEntries: 64)
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())
    @MainActor private static var nsCache = BoundedCache<FontKey, NSFont>(maximumEntries: 64)

    private static func registerFontsIfNeeded(_ state: inout State) {
        guard !state.registered else { return }
        state.registered = true
        for file in ["inter-latin", "inter-tight-latin"] {
            guard let url = DropletArtwork.resourceURL(named: file, extension: "ttf", subdirectory: "Fonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func register() {
        state.withLock { registerFontsIfNeeded(&$0) }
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

    private static func makeNSFont(_ family: Family, size: CGFloat, axis: Int, weight: Font.Weight) -> NSFont {
        // Variable fonts: set the weight axis directly; asking for a named
        // style would only ever find the default instance.
        let wght = 0x7767_6874 // 'wght'
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family.rawValue,
            .variation: [NSNumber(value: wght): NSNumber(value: Double(axis))],
        ])
        if let nsFont = NSFont(descriptor: descriptor, size: size), nsFont.familyName == family.rawValue {
            return nsFont
        }
        return NSFont.systemFont(ofSize: size, weight: nsWeight(weight))
    }

    static func font(_ family: Family, size: CGFloat, weight: Font.Weight) -> Font {
        let axis = axisValue(weight)
        let key = FontKey(family: family, size: size, axis: axis)
        return state.withLock { current in
            registerFontsIfNeeded(&current)
            if let cached = current.cache[key] { return cached }
            let resolved = makeNSFont(family, size: size, axis: axis, weight: weight)
            let font = resolved.familyName == family.rawValue ? Font(resolved) : .system(size: size, weight: weight)
            current.cache.insert(font, forKey: key)
            return font
        }
    }

    @MainActor
    static func nsFont(_ family: Family, size: CGFloat, weight: Font.Weight) -> NSFont {
        let axis = axisValue(weight)
        let key = FontKey(family: family, size: size, axis: axis)
        if let cached = nsCache[key] { return cached }
        register()
        let resolved = makeNSFont(family, size: size, axis: axis, weight: weight)
        nsCache.insert(resolved, forKey: key)
        return resolved
    }

    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }

    private static func axisValue(_ weight: Font.Weight) -> Int {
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
        let utf8 = hex.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        @inline(__always)
        func isASCIIAlphanumeric(_ b: UInt8) -> Bool {
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
        }
        while start < end, !isASCIIAlphanumeric(utf8[start]) {
            utf8.formIndex(after: &start)
        }
        while end > start {
            let prev = utf8.index(before: end)
            if isASCIIAlphanumeric(utf8[prev]) { break }
            end = prev
        }
        let cleanedLength = utf8.distance(from: start, to: end)
        var value: UInt64 = 0
        var idx = start
        while idx < end {
            let byte = utf8[idx]
            let digit: UInt64
            if byte >= 48 && byte <= 57 {
                digit = UInt64(byte - 48)
            } else if byte >= 65 && byte <= 70 {
                digit = UInt64(byte - 55)
            } else if byte >= 97 && byte <= 102 {
                digit = UInt64(byte - 87)
            } else {
                break
            }
            value = (value &<< 4) | digit
            utf8.formIndex(after: &idx)
        }
        let inv255 = 1.0 / 255.0
        let r, g, b, a: Double
        if cleanedLength == 8 {
            r = Double((value >> 24) & 0xFF) * inv255
            g = Double((value >> 16) & 0xFF) * inv255
            b = Double((value >> 8) & 0xFF) * inv255
            a = Double(value & 0xFF) * inv255
        } else {
            r = Double((value >> 16) & 0xFF) * inv255
            g = Double((value >> 8) & 0xFF) * inv255
            b = Double(value & 0xFF) * inv255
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
// The droplet icons shipped on getdroppy.app are the real product art, so the
// app uses the same files instead of look-alike SF Symbols.

enum DropletArtwork {
    private static let map: [String: String] = [
        "nowPlaying": "now-playing-132",
        "calendar": "calendar-132",
        "notes": "notes-132",
        "pomodoro": "pomodoro-132",
        "system": "system-stats-132",
        "lyrics": "lyrics-132",
        "agents": "agents-132",
        "weather": "weather-132",
        "live": "live-activities-132",
    ]

    /// NSCache is thread-safe; the shared box states that invariant once and
    /// the cache is bounded to the small shipped-artwork set rather than letting
    /// every future caller grow it without a decision.
    private static let cache: UncheckedSendableBox<NSCache<NSString, NSImage>> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 16
        return UncheckedSendableBox(cache)
    }()

    static func image(for id: String) -> NSImage? {
        if let cached = cache.value.object(forKey: id as NSString) { return cached }
        guard let file = map[id], let url = resourceURL(named: file, extension: "png") else { return nil }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.value.setObject(image, forKey: id as NSString)
        return image
    }

    static var appIcon: NSImage? {
        if let cached = cache.value.object(forKey: "droppy" as NSString) { return cached }
        guard let url = resourceURL(named: "droppy-512", extension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache.value.setObject(image, forKey: "droppy" as NSString)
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

// MARK: - Surfaces

struct DroppyWindowBackground: View {
    var body: some View {
        ZStack {
            DroppyUI.window
            RadialGradient(
                colors: [DroppyUI.blue.opacity(0.30), .clear],
                center: UnitPoint(x: 0.18, y: -0.08),
                startRadius: 0,
                endRadius: 720
            )
            RadialGradient(
                colors: [Color(hex: "#7B6BFF").opacity(0.16), .clear],
                center: UnitPoint(x: 0.92, y: 1.05),
                startRadius: 0,
                endRadius: 620
            )
            LinearGradient(
                colors: [.clear, .black.opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

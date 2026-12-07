import AppKit
import CoreText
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
    static let window = Color(hex: "#08080B")
    static let panel = Color(hex: "#101015")
    /// Cards sit a little proud of the black island. Lifted from 0.045/0.075
    /// so rows read as separate panes without changing any layout.
    static let card = Color.white.opacity(0.065)
    static let cardRaised = Color.white.opacity(0.105)
    static let cardSunken = Color.black.opacity(0.35)
    static let stroke = Color.white.opacity(0.12)
    static let strokeStrong = Color.white.opacity(0.2)

    // Type
    static let text = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.56)
    static let textTertiary = Color.white.opacity(0.42)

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
        let snapped: CGFloat
        switch size {
        case ..<9: snapped = TextSize.caption
        case ..<10.75: snapped = size <= 9.5 ? TextSize.caption : TextSize.body
        case ..<12: snapped = TextSize.body
        case ..<13.5: snapped = TextSize.emphasis
        default: return display(max(size, TextSize.title), weight)
        }
        return DroppyFonts.font(.inter, size: snapped, weight: weight)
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

    private static let cache = NSCache<NSString, NSImage>()

    static func image(for id: String) -> NSImage? {
        if let cached = cache.object(forKey: id as NSString) { return cached }
        guard let file = map[id], let url = resourceURL(named: file, extension: "png") else { return nil }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }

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

struct DropletGlyph: View {
    let id: String
    var size: CGFloat = 44
    var symbol: String = "circle.fill"
    var tint: Color = DroppyUI.accent

    var body: some View {
        Group {
            if let image = DropletArtwork.image(for: id) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.95), tint.opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
            }
        }
        .frame(width: size, height: size)
    }
}

struct DroppyMark: View {
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: "square.stack.3d.up")
            .font(.system(size: size * 0.65, weight: .medium))
            .foregroundStyle(DroppyUI.textSecondary)
            .frame(width: size, height: size)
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

/// The near-black card used across the site: subtle fill, hairline border and a
/// soft top highlight so it reads as glass rather than a flat rectangle.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = DroppyUI.rCard
    var fill: Color = DroppyUI.card
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.045), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
    }
}

struct IconBadge: View {
    let symbol: String
    var tint: Color = DroppyUI.accent
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(tint)
            }
    }
}

// MARK: - Controls

struct DroppyButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Kind { case primary, glass, ghost }

    var kind: Kind = .glass
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DroppyUI.font(compact ? 11.5 : 12.5, .semibold))
            .foregroundStyle(kind == .primary ? Color.white : DroppyUI.text)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 6 : 9)
            .background {
                Capsule(style: .continuous)
                    .fill(background)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(kind == .primary ? .clear : DroppyUI.strokeStrong, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }

    private var background: AnyShapeStyle {
        switch kind {
        case .primary:
            AnyShapeStyle(LinearGradient(colors: [DroppyUI.blue, Color(hex: "#3A40F0")], startPoint: .top, endPoint: .bottom))
        case .glass:
            AnyShapeStyle(Color.white.opacity(0.07))
        case .ghost:
            AnyShapeStyle(Color.clear)
        }
    }
}

struct PillTabBar<Item: Hashable & Identifiable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(DroppyUI.font(11, .semibold))
                        .foregroundStyle(selection == item ? DroppyUI.text : DroppyUI.textSecondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background {
                            if selection == item {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                                    }
                                    .clipShape(Capsule(style: .continuous))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(DroppyUI.cardSunken, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous).strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
        .clipShape(Capsule(style: .continuous))
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String?
    var trailing: AnyView?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DroppyUI.display(16, .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(DroppyUI.text)
                if let subtitle {
                    Text(subtitle)
                        .font(DroppyUI.font(11))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
            }
            Spacer(minLength: 12)
            if let trailing { trailing }
        }
    }
}

/// A compact switch in Droppy's own type, rather than the system control.
struct DroppySwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                configuration.isOn.toggle()
            }
        } label: {
            Capsule(style: .continuous)
                .fill(
                    configuration.isOn
                        ? AnyShapeStyle(LinearGradient(colors: [DroppyUI.blue, Color(hex: "#3A40F0")], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.white.opacity(0.13))
                )
                .frame(width: 32, height: 18)
                .overlay {
                    Circle()
                        .fill(.white)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                        .padding(2)
                        .frame(maxWidth: .infinity, alignment: configuration.isOn ? .trailing : .leading)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct TagPill: View {
    let text: String
    var tint: Color = DroppyUI.accent
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 8, weight: .bold))
            }
            Text(text).font(DroppyUI.font(9.5, .semibold))
        }
        // A pill is one line: in a crowded header "9 overdue" used to wrap onto
        // two lines and stretch the capsule instead of the subtitle giving way.
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Rows in the island are mouse-first, so they brighten under the pointer.
/// `base` keeps the resting surface; `hover` is the pointer-over surface.
struct HoverRowStyle: ViewModifier {
    var base: Double = 0.035
    var hover: Double = 0.085
    var radius: CGFloat = 7
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                .white.opacity(hovering ? hover : base),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { entering in
                withAnimation(.easeOut(duration: 0.12)) { hovering = entering }
            }
    }
}

/// A hover wash for buttons that draw their own surface: a faint white layer
/// fades in over the label. `radius: 99` renders as a circle or capsule.
struct HoverSheen: ViewModifier {
    var radius: CGFloat
    var amount: Double = 0.055
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.white.opacity(hovering ? amount : 0))
                    .allowsHitTesting(false)
            }
            .onHover { entering in
                withAnimation(.easeOut(duration: 0.12)) { hovering = entering }
            }
    }
}

/// The island's `.plain` replacement: same resting look, plus a soft press
/// response so every tappable thing gives a little under the click.
struct DroppyPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
            Text(title)
                .font(DroppyUI.font(12.5, .semibold))
                .foregroundStyle(DroppyUI.text)
            if let subtitle {
                Text(subtitle)
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shared player bits

struct PlayerProgressBar: View {
    @ObservedObject var player: NowPlayingService
    var showsTimes = true
    var tint: Color = .white

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, proxy.size.width * player.progress))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onEnded { value in
                        player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                    }
                )
            }
            .frame(height: 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s("Playback position"))
            .accessibilityValue(L10n.f("%lld percent", Int(player.progress * 100)))
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 0.05 : -0.05
                player.seek(toFraction: player.progress + delta)
            }

            if showsTimes {
                HStack {
                    Text(clock(player.elapsed))
                    Spacer()
                    Text("-" + clock(max(0, player.duration - player.elapsed)))
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.48))
            }
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct TransportControls: View {
    @ObservedObject var player: NowPlayingService
    var size: CGFloat = 17
    var spacing: CGFloat = 26

    var body: some View {
        HStack(spacing: spacing) {
            transportIcon("backward.fill", label: L10n.s("Previous track"), size: size) { player.previous() }
            Button { player.playPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: size + 6))
                    .frame(width: size + 18, height: size + 18)
                    .contentShape(Circle())
            }
            .accessibilityLabel(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
            .modifier(HoverSheen(radius: 99, amount: 0.08))
            transportIcon("forward.fill", label: L10n.s("Next track"), size: size) { player.next() }
        }
        .buttonStyle(DroppyPressStyle())
        .foregroundStyle(.white)
    }

    private func transportIcon(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
        .modifier(HoverSheen(radius: 99, amount: 0.08))
    }
}

struct WaveformBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var player: NowPlayingService
    var height: CGFloat = 16
    var width: CGFloat = 22

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [DroppyUI.pink, DroppyUI.accent],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.5, height: barHeight(index))
            }
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: player.isPlaying)
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base: [CGFloat] = [0.45, 1.0, 0.65, 0.85]
        return height * base[index % base.count]
    }
}

/// Compact now-playing card used in the sidebar and the menu bar popup.
struct MiniNowPlaying: View {
    @ObservedObject var player: NowPlayingService
    var compact = false

    var body: some View {
        HStack(spacing: 10) {
            ArtworkTile(cornerRadius: compact ? 7 : 9)
                .frame(width: compact ? 28 : 34, height: compact ? 28 : 34)

            VStack(alignment: .leading, spacing: 1) {
                Text(player.trackName)
                    .font(DroppyUI.font(compact ? 10.5 : 11.5, .semibold))
                    .lineLimit(1)
                Text(player.artistName)
                    .font(DroppyUI.font(compact ? 9 : 10))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button { player.playPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .background(.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(DroppyUI.text)
        }
        .padding(compact ? 8 : 10)
        .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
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

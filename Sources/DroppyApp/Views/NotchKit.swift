import AppKit
import SwiftUI

// Shared pieces for the black notch panel, so every page reads the same way:
// a mood orb and plain title on the left, an UPPERCASE monospace status tag on
// the right, monospace state lines, small agent tiles and dark inner cards.

/// The notch shell's fixed geometry, kept in one place: every page header,
/// status tag, surface and the pager read the same numbers, so switching tabs
/// never moves the title, changes a corner or re-spaces a divider.
enum NotchMetrics {
    /// One header row on every tab, tall enough for a title with its subtitle
    /// beneath it without the hairline striking the second line.
    static let headerHeight: CGFloat = 34
    /// The leading mark's slot. An orb page and a pip page keep the same
    /// column, so every page title starts on the same x.
    static let headerMarkSlot: CGFloat = 20
    static let headerSpacing: CGFloat = 8
    static let headerTitleSize: CGFloat = 15.5
    static let headerSubtitleSize: CGFloat = 9.5
    /// The subtitle's line is reserved even when a page has none, so the
    /// title's baseline is the same on every tab.
    static let headerSubtitleLineHeight: CGFloat = 11.5
    static let headerTagSize: CGFloat = 10.5
    /// Between the header and the body, and between body sections.
    static let pageSpacing: CGFloat = 12
    /// Every hairline in the notch is this weight.
    static let hairlineWidth: CGFloat = 0.5
    static let hairlineOpacity: Double = 0.11
    static let surfaceCorner: CGFloat = DroppyUI.rTile
    static let surfaceStroke: CGFloat = 0.75
    static let cardPadding: CGFloat = 12
}

enum NotchType {
    /// Status tags, state lines and card titles: small, spaced, monospace.
    static func caps(_ size: CGFloat = NotchMetrics.headerTagSize) -> Font { DroppyUI.mono(size) }
    static func mono(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font { DroppyUI.mono(size, weight) }
    static let capsTracking: CGFloat = 1.1
}

/// "5 RUNNING", "RUNNING · EDITING CHECKOUT.TS": uppercase monospace text.
struct CapsText: View {
    let text: String
    var tint: Color = .white.opacity(0.5)
    var size: CGFloat = NotchMetrics.headerTagSize

    init(_ text: String, tint: Color = .white.opacity(0.5), size: CGFloat = NotchMetrics.headerTagSize) {
        self.text = text
        self.tint = tint
        self.size = size
    }

    var body: some View {
        Text(text.uppercased())
            .font(NotchType.caps(size))
            .tracking(NotchType.capsTracking)
            .foregroundStyle(tint)
            .lineLimit(1)
            // A crowded header truncates the tag rather than pushing a page
            // control off the 432pt page.
            .truncationMode(.tail)
            .allowsTightening(true)
            // Spoken in the case it was written in, not the caps it is drawn in.
            .accessibilityLabel(Text(text))
    }
}

/// What the orb is feeling: it follows the most urgent agent.
enum OrbMood: Equatable {
    case idle, working, waiting, error, done

    init(_ state: AgentDisplayState) {
        switch state {
        case .waiting: self = .waiting
        case .errored, .stuck: self = .error
        case .running: self = .working
        case .done: self = .done
        case .observing: self = .idle
        }
    }

    var tint: Color {
        switch self {
        case .idle: Color(hex: "#A9C4FF")
        case .working: DroppyUI.activity
        case .waiting: DroppyUI.amber
        case .error: DroppyUI.danger
        case .done: DroppyUI.success
        }
    }
}

/// A small glossy orb. Idle breathes slowly, working pulses steadily, waiting
/// pulses amber and faster, error holds red, done flashes green once.
struct MoodOrb: View {
    let mood: OrbMood
    var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false
    @State private var flash = false

    var body: some View {
        ZStack {
            Circle()
                .fill(mood.tint.opacity(0.22))
                .frame(width: size * 1.7, height: size * 1.7)
                .blur(radius: size * 0.45)
                .opacity(glow)
            Circle()
                .fill(RadialGradient(colors: [.white, mood.tint, mood.tint.opacity(0.55)],
                                     center: UnitPoint(x: 0.36, y: 0.32), startRadius: 0, endRadius: size * 0.62))
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .scaleEffect(scale)
        }
        .frame(width: size * 1.9, height: size * 1.9)
        .onAppear(perform: restart)
        .onChange(of: mood) { _, _ in restart() }
        // The orb is a glanceable colour, not a control: the page's status tag
        // and the row's text already say the same thing in words.
        .accessibilityHidden(true)
    }

    private var period: Double {
        switch mood {
        case .idle: 3.2
        case .working: 1.3
        case .waiting: 0.8
        case .error, .done: 0
        }
    }

    private var scale: CGFloat {
        if mood == .done { return flash ? 1.25 : 1 }
        guard period > 0, !reduceMotion else { return 1 }
        let depth: CGFloat = mood == .idle ? 0.05 : 0.1
        return phase ? 1 : 1 - depth
    }

    private var glow: Double {
        if mood == .done { return flash ? 1 : 0.35 }
        if mood == .error { return 0.6 }
        guard period > 0, !reduceMotion else { return 0.4 }
        return phase ? 0.85 : 0.25
    }

    private func restart() {
        phase = false
        flash = false
        guard !reduceMotion else { return }
        if mood == .done {
            withAnimation(.easeOut(duration: 0.18)) { flash = true }
            withAnimation(.easeIn(duration: 0.6).delay(0.25)) { flash = false }
        } else if period > 0 {
            withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true)) { phase = true }
        }
    }
}

/// A small rounded tile per agent tool. Droppy's own symbols, not the makers' logos.
struct AgentToolTile: View {
    let tool: String
    var size: CGFloat = 24

    var body: some View {
        if let icon = AgentAppIcons.icon(for: tool) {
            // The installed app's own icon, read from the app at runtime and
            // never bundled. macOS icons carry a transparent margin, so draw a
            // little larger than the tile to match its size.
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size * 1.22, height: size * 1.22)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            symbolTile
        }
    }

    private var corner: CGFloat { size * 0.26 }

    private var symbolTile: some View {
        let style = Self.style(tool)
        return RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(style.background)
            .frame(width: size, height: size)
            .overlay {
                if tool.lowercased().hasPrefix("grok") {
                    GrokMark(ink: style.ink, background: style.background)
                        .frame(width: size, height: size)
                } else {
                    Image(systemName: style.symbol)
                        .font(DroppyUI.font(size * 0.48, .semibold))
                        .foregroundStyle(style.ink)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    static func style(_ tool: String) -> (symbol: String, background: Color, ink: Color) {
        switch tool.lowercased() {
        case let t where t.hasPrefix("claude"): ("sparkle", Color(hex: "#F3E6D8"), Color(hex: "#D9714E"))
        case let t where t.hasPrefix("codex"): ("terminal.fill", Color(hex: "#EDEFFF"), Color(hex: "#4F5BEA"))
        case let t where t.hasPrefix("gemini"): ("diamond.fill", Color(hex: "#E3EEFF"), Color(hex: "#3E7BFA"))
        case let t where t.hasPrefix("cursor"): ("cursorarrow", Color(hex: "#1C1C1E"), .white)
        case let t where t.hasPrefix("copilot"): ("airplane", Color(hex: "#1F2A37"), Color(hex: "#C9D7E8"))
        case let t where t.hasPrefix("t3"): ("square.stack.3d.up.fill", Color(hex: "#202024"), Color(hex: "#E8E8EA"))
        case let t where t.hasPrefix("grok"): ("circle.slash", Color(hex: "#111113"), .white)
        case let t where t.hasPrefix("opencode"): ("chevron.left.forwardslash.chevron.right", Color(hex: "#18181B"), .white)
        case let t where t.hasPrefix("antigravity"): ("arrow.up.circle.fill", Color(hex: "#E8F0FE"), Color(hex: "#4285F4"))
        case let t where t.hasPrefix("devin"): ("memorychip", Color(hex: "#101418"), Color(hex: "#8AB4FF"))
        default: ("cpu", Color(hex: "#202024"), .white.opacity(0.8))
        }
    }
}

/// Grok's tile mark: a ring cut by a diagonal stroke. Drawn rather than an
/// SF Symbol so the slash can knock a gap out of the ring at any size.
struct GrokMark: View {
    let ink: Color
    let background: Color

    var body: some View {
        Canvas { context, canvas in
            let s = min(canvas.width, canvas.height)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            let ring = Path(ellipseIn: CGRect(x: 0.27 * s, y: 0.27 * s, width: 0.46 * s, height: 0.46 * s))
            context.stroke(ring, with: .color(ink), lineWidth: 0.08 * s)
            var slash = Path()
            slash.move(to: point(0.24, 0.78))
            slash.addLine(to: point(0.78, 0.24))
            context.stroke(slash, with: .color(background), style: StrokeStyle(lineWidth: 0.16 * s, lineCap: .round))
            context.stroke(slash, with: .color(ink), style: StrokeStyle(lineWidth: 0.07 * s, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Agent apps installed on this Mac, by bundle identifier, so a row can wear
/// the real app's icon. Looked up once per tool name and kept for the run.
@MainActor
enum AgentAppIcons {
    private static let bundles: [(prefix: String, ids: [String])] = [
        ("claude", ["com.anthropic.claudefordesktop"]),
        // The Codex app ships as ChatGPT.app under Codex's identifier.
        ("codex", ["com.openai.codex"]),
        ("opencode", ["ai.opencode.desktop"]),
        ("antigravity", ["com.google.antigravity"]),
        ("t3", ["com.t3tools.t3code"]),
        ("cursor", ["com.todesktop.230313mzl4w4u92"]),
    ]
    private static var cache = BoundedCache<String, NSImage?>(maximumEntries: 16)

    static func icon(for tool: String) -> NSImage? {
        let key = tool.lowercased()
        if let cached = cache[key] { return cached }
        let ids = bundles.first { key.hasPrefix($0.prefix) }?.ids ?? []
        let icon = ids.lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .first
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache.insert(icon, forKey: key)
        return icon
    }
}

/// The refined Liquid Glass surface shared by the notch's cards and rows: a
/// frosted translucent pane with specular top highlight, optional tint wash,
/// and multi-stop refractive rim. Purely visual — it adds no size, so pages
/// keep their fixed heights. Automatically flattens under Reduce Transparency.
struct NotchSurface: ViewModifier {
    var tint: Color? = nil
    var highlighted: Bool = false
    var corner: CGFloat = NotchMetrics.surfaceCorner

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    private var useGlass: Bool { !reduceTransparency && !snapshotReduceTransparency }

    func body(content: Content) -> some View {
        let base = tint ?? Color.white
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let highContrast = DroppyUI.increasedContrast
        content
            .background {
                ZStack {
                    if useGlass {
                        // Airy translucent Liquid Glass: light enough for the refracted
                        // desktop behind the shell to glow through, smoked just enough
                        // for crisp white typography.
                        shape.fill(Color(hex: "#0A0C12").opacity(highlighted ? 0.28 : 0.22))
                        shape.fill(Color.white.opacity(highlighted ? 0.085 : 0.055))
                    } else {
                        shape.fill(Color(hex: "#0D0E12").opacity(highlighted ? 0.90 : 0.84))
                    }
                    if highlighted, tint != nil {
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: base.opacity(0.26), location: 0),
                                    .init(color: base.opacity(0.11), location: 0.50),
                                    .init(color: base.opacity(0.05), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else {
                        // Diagonal top specular highlight + gentle bottom refraction lift.
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(useGlass ? 0.13 : 0.05), location: 0),
                                    .init(color: Color.white.opacity(useGlass ? 0.035 : 0.015), location: 0.30),
                                    .init(color: Color.clear, location: 0.68),
                                    .init(color: Color.white.opacity(useGlass ? 0.04 : 0), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
                .clipShape(shape)
            }
            .overlay {
                shape.strokeBorder(
                    LiquidGlassRim.card(tint: tint, highlighted: highlighted, highContrast: highContrast),
                    lineWidth: NotchMetrics.surfaceStroke
                )
            }
    }
}

/// Zero-GeometryReader proportional progress bar: avoids layout double-passes
/// inside scrolling lists while keeping crisp capsule geometry.
struct CleanProgressBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 4
    var trackOpacity: Double = 0.10

    var body: some View {
        let clamped = max(0, min(1, fraction))
        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(trackOpacity))
            if clamped > 0 {
                Capsule(style: .continuous)
                    .fill(tint)
                    .scaleEffect(x: max(0.02, clamped), y: 1, anchor: .leading)
            }
        }
        .frame(height: height)
        .clipShape(Capsule(style: .continuous))
        .accessibilityHidden(true)
    }
}

/// One hairline for the shell: faded at both ends under the header, flat
/// between body sections. Drawn, not a layout view, so it adds no height.
struct NotchHairline: View {
    var faded = false

    var body: some View {
        Group {
            if faded {
                LinearGradient(
                    colors: [.clear, Color.primary.opacity(NotchMetrics.hairlineOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            } else {
                Color.primary.opacity(NotchMetrics.hairlineOpacity)
            }
        }
        .frame(height: NotchMetrics.hairlineWidth)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func notchSurface(tint: Color? = nil, highlighted: Bool = false, corner: CGFloat = NotchMetrics.surfaceCorner) -> some View {
        modifier(NotchSurface(tint: tint, highlighted: highlighted, corner: corner))
    }
}

/// The Liquid Glass card inside the panel that holds a replay, an approval or a lap.
struct NotchCard: ViewModifier {
    var highlight: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(NotchMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface(tint: highlight, highlighted: highlight != nil)
    }
}

extension View {
    func notchCard(highlight: Color? = nil) -> some View { modifier(NotchCard(highlight: highlight)) }
}

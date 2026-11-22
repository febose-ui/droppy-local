import AppKit
import SwiftUI

// Shared pieces for the black notch panel, so every page reads the same way:
// a mood orb and plain title on the left, an UPPERCASE monospace status tag on
// the right, monospace state lines, small agent tiles and dark inner cards.

enum NotchType {
    /// Status tags, state lines and card titles: small, spaced, monospace.
    static func caps(_ size: CGFloat = 10.5) -> Font { .system(size: size, weight: .regular, design: .monospaced) }
    static func mono(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .monospaced) }
    static let capsTracking: CGFloat = 1.1
}

/// "5 RUNNING", "RUNNING · EDITING CHECKOUT.TS": uppercase monospace text.
struct CapsText: View {
    let text: String
    var tint: Color = .white.opacity(0.5)
    var size: CGFloat = 10.5

    init(_ text: String, tint: Color = .white.opacity(0.5), size: CGFloat = 10.5) {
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
        case .working: DroppyUI.rest
        case .waiting: DroppyUI.amber
        case .error: DroppyUI.test
        case .done: Color(hex: "#34D399")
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
        .accessibilityLabel(Text("Mood: \(String(describing: mood))"))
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

    private var symbolTile: some View {
        let style = Self.style(tool)
        return RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(style.background)
            .frame(width: size, height: size)
            .overlay {
                if tool.lowercased().hasPrefix("grok") {
                    GrokMark(ink: style.ink, background: style.background)
                        .frame(width: size, height: size)
                } else {
                    Image(systemName: style.symbol)
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundStyle(style.ink)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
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
    private static var cache: [String: NSImage?] = [:]

    static func icon(for tool: String) -> NSImage? {
        let key = tool.lowercased()
        if let cached = cache[key] { return cached }
        let ids = bundles.first { key.hasPrefix($0.prefix) }?.ids ?? []
        let icon = ids.lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .first
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache[key] = .some(icon)
        return icon
    }
}

/// The refined surface shared by the notch's cards and rows: a soft vertical
/// wash with a hairline top highlight and a faint edge. Purely visual — it
/// adds no size, so pages keep their fixed heights. `tint` lets a card pick up
/// the colour of the thing it represents (a tile, a state, a subject).
struct NotchSurface: ViewModifier {
    var tint: Color? = nil
    var highlighted: Bool = false
    var corner: CGFloat = DroppyUI.rTile

    func body(content: Content) -> some View {
        let base = tint ?? Color.white
        content
            .background {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                base.opacity(highlighted ? 0.16 : 0.085),
                                base.opacity(highlighted ? 0.07 : 0.03),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(highlighted ? 0.2 : 0.13), .white.opacity(0.045)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
    }
}

extension View {
    func notchSurface(tint: Color? = nil, highlighted: Bool = false, corner: CGFloat = DroppyUI.rTile) -> some View {
        modifier(NotchSurface(tint: tint, highlighted: highlighted, corner: corner))
    }
}

/// The dark card inside the panel that holds a replay, an approval or a lap.
struct NotchCard: ViewModifier {
    var highlight: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: "#0F1013"), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(highlight?.opacity(0.45) ?? .white.opacity(0.09), lineWidth: 1)
            }
    }
}

extension View {
    func notchCard(highlight: Color? = nil) -> some View { modifier(NotchCard(highlight: highlight)) }
}

/// "Allow ↵", "Always ⇧↵", "Deny esc": a capsule with its key.
struct KeycapButton: View {
    enum Style { case primary, secondary, destructive }
    let title: String
    let key: String
    var style: Style = .secondary
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                if !key.isEmpty { Text(key).font(.system(size: 10.5, weight: .medium)).opacity(0.7) }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10.5)
            .frame(height: 27)
            .fixedSize()
            .background(background, in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private var foreground: Color {
        switch style {
        case .primary: .black.opacity(0.88)
        case .secondary: .white.opacity(0.9)
        case .destructive: Color(hex: "#FF7A70")
        }
    }

    private var background: Color {
        style == .primary ? Color.white.opacity(0.95) : Color.white.opacity(0.1)
    }
}

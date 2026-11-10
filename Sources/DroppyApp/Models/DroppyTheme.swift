import AppKit
import SwiftUI

enum IslandFinish: String, CaseIterable, Identifiable {
    /// Flat charcoal, the default. Its raw value predates Dynamic Glass.
    case dynamic
    /// Droppy's Dynamic Glass: black at the notch, melting into glass.
    case dynamicGlass
    /// Clear glass all the way down, black only where it meets the notch.
    case liquid
    case solid

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dynamic: "Charcoal"
        case .dynamicGlass: "Dynamic Glass"
        case .liquid: "Liquid Glass"
        case .solid: "Black"
        }
    }

    /// Short enough for the menu popup's four thumbnails.
    var shortName: String {
        switch self {
        case .dynamic: "Charcoal"
        case .dynamicGlass: "Dynamic"
        case .liquid: "Liquid"
        case .solid: "Black"
        }
    }

    var icon: String {
        switch self {
        case .dynamic: "circle.lefthalf.filled"
        case .dynamicGlass: "circle.bottomhalf.filled"
        case .liquid: "drop.fill"
        case .solid: "circle.fill"
        }
    }

    var isGlass: Bool { self == .dynamicGlass || self == .liquid }

    /// How much black lies over the glass down an open island of `height`,
    /// whose notch takes the first `topInset` points. Every finish is solid
    /// black across the notch, then eases (never steps) towards its lip value:
    /// flat finishes only in the last stretch, Dynamic Glass all the way down
    /// from just under the notch, Liquid Glass within the first third.
    func blackStops(topInset: CGFloat, height: CGFloat) -> [(location: CGFloat, opacity: Double)] {
        let notch = min(0.9, max(0, topInset / max(1, height)))
        switch self {
        case .dynamic, .solid:
            return Self.easedStops(from: 0.8, to: 1, lip: 0.62)
        case .dynamicGlass:
            return Self.easedStops(from: max(notch, 0.16), to: 1, lip: 0.04)
        case .liquid:
            return Self.easedStops(from: notch, to: min(1, notch + 0.34), lip: 0.14)
        }
    }

    /// Black at 1 until `from`, then down to `lip` at `to` along a smootherstep
    /// curve. Its slope is zero at both ends, so there is no line where the
    /// melt begins or ends, and it is sampled finely enough not to show facets.
    static func easedStops(from: CGFloat, to: CGFloat, lip: Double, samples: Int = 24) -> [(location: CGFloat, opacity: Double)] {
        let start = min(max(0, from), 1)
        let end = min(max(start, to), 1)
        var stops: [(location: CGFloat, opacity: Double)] = start > 0 ? [(0, 1)] : []
        for index in 0...samples {
            let t = Double(index) / Double(samples)
            let eased = t * t * t * (t * (t * 6 - 15) + 10)
            stops.append((start + (end - start) * CGFloat(t), 1 - (1 - lip) * eased))
        }
        if end < 1 { stops.append((1, lip)) }
        return stops
    }
}

/// The desktop behind the island, blurred. SwiftUI's own materials don't
/// promise to reach behind a window, so the glass finishes ask AppKit.
struct GlassBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

enum IslandMenuIcon: String, CaseIterable, Identifiable {
    case stack, sparkles, moon
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .stack: "square.stack.3d.up"
        case .sparkles: "sparkles"
        case .moon: "moon"
        }
    }
    var name: String { rawValue.capitalized }
}

enum DroppyPalette {
    static let defaultAccent = "#34D399"
    static let presets = [
        "#6E7BF2", "#1219ED", "#8B5CF6", "#AF52DE",
        "#FF2D92", "#FF453A", "#FF9F0A", "#FFD60A",
        "#34D399", "#64D2FF", "#0A84FF", "#F5F5F7"
    ]

    /// Text and icons on a filled accent: dark on bright accents (green,
    /// yellow, white), white on deep ones (blue, purple, pink).
    static func onAccent(_ hex: String) -> Color {
        guard let c = NSColor(hex: hex)?.usingColorSpace(.sRGB) else { return .white }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        return luminance > 0.36 ? Color.black.opacity(0.86) : .white
    }

    static func color(_ hex: String) -> Color {
        guard let nsColor = NSColor(hex: hex) else { return Color(red: 110 / 255, green: 123 / 255, blue: 242 / 255) }
        return Color(nsColor: nsColor)
    }
}

struct IslandBackground: View {
    let finish: IslandFinish
    let cornerRadius: CGFloat
    var tint: Color? = nil
    var artwork: NSImage? = nil

    var body: some View {
        // Charcoal (the default) and Black are flat, crisp surfaces. Only Liquid
        // Glass keeps the frosted blend, which also picks up the wallpaper.
        switch finish {
        case .dynamic:
            Color(hex: "#0B0B0D")
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .solid:
            Color.black
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .dynamicGlass, .liquid:
            glass
        }
    }

    private var glass: some View {
        ZStack {
            // Neutral graphite base: a touch lifted from pure black at the
            // bottom so the glass has depth without picking up a colour cast.
            LinearGradient(
                colors: [Color(hex: "#050506"), Color(hex: "#0E0F12")],
                startPoint: .top,
                endPoint: .bottom
            )

            if let artwork {
                GeometryReader { proxy in
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 44)
                        .opacity(finish == .solid ? 0.04 : 0.10)
                        .overlay(Color.black.opacity(0.70))
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.25), location: 0),
                                    .init(color: .black.opacity(0.85), location: 0.55),
                                    .init(color: .black, location: 1),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                }
                .clipped()
            }

            if finish != .solid {
                // Glass melts in from the bottom, the way it does on getdroppy.app:
                // pure black at the notch, soft material toward the lower edge.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(finish == .liquid ? 0.55 : 0.30)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.24),
                                .init(color: .black.opacity(0.55), location: 0.62),
                                .init(color: .black, location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }

                LinearGradient(
                    colors: [.clear, .white.opacity(finish == .dynamic ? 0.025 : 0.05)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [(tint ?? DroppyUI.accent).opacity(artwork == nil ? 0.04 : 0.08), .clear],
                    center: UnitPoint(x: 0.86, y: 1.1),
                    startRadius: 0,
                    endRadius: 340
                )
                .blendMode(.plusLighter)

                if let tint {
                    RadialGradient(
                        // Without album art the accent is only a hint; the
                        // stronger wash is kept for the Music tab's artwork.
                        colors: [tint.opacity(artwork == nil ? 0.07 : 0.14), .clear],
                        center: UnitPoint(x: 0.12, y: 1.15),
                        startRadius: 0,
                        endRadius: 420
                    )
                    .blendMode(.plusLighter)

                    LinearGradient(
                        colors: [.clear, tint.opacity(artwork == nil ? 0.015 : 0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

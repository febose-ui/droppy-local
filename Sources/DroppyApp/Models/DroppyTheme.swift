import AppKit
import SwiftUI

enum IslandFinish: String, CaseIterable, Identifiable {
    case dynamic
    case liquid
    case solid

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dynamic: "Charcoal"
        case .liquid: "Liquid Glass"
        case .solid: "Black"
        }
    }

    var icon: String {
        switch self {
        case .dynamic: "circle.lefthalf.filled"
        case .liquid: "drop.fill"
        case .solid: "circle.fill"
        }
    }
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
        case .liquid:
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

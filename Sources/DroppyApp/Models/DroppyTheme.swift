import AppKit
import os
import SwiftUI

enum IslandFinish: String, CaseIterable, Identifiable {
    /// Flat charcoal, the default. Its raw value predates Dynamic Glass.
    case dynamic
    /// Droppy's Dynamic Glass: black at the notch, melting into glass.
    case dynamicGlass
    /// Liquid Glass all the way down, black only where it meets the notch.
    /// The default since pass 24 (2026-12-05).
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
            // Black only as far as the camera housing, gone within a short
            // melt: the rest is glass with just enough dimming to read on a
            // white page.
            return Self.easedStops(from: notch, to: min(1, notch + 0.13), lip: 0.2)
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
            // Written from the lip up so the last sample is exactly `lip`
            // (`1 - (1 - lip) * 1` can land a hair under it, a tiny upturn).
            stops.append((start + (end - start) * CGFloat(t), lip + (1 - lip) * (1 - eased)))
        }
        if end < 1 { stops.append((1, lip)) }
        return stops
    }

    private struct StopCacheKey: Hashable, Sendable {
        let finish: IslandFinish
        let topInsetBits: UInt64
        let heightBits: UInt64
    }

    private static let stopCache = OSAllocatedUnfairLock(
        initialState: BoundedCache<StopCacheKey, [Gradient.Stop]>(maximumEntries: 16)
    )

    /// Cached SwiftUI `Gradient.Stop` array so `ShelfPanel` body evaluations
    /// during opens, closes, and tab switches avoid rebuilding 26 stops each frame.
    func cachedBlackGradientStops(topInset: CGFloat, height: CGFloat) -> [Gradient.Stop] {
        let key = StopCacheKey(
            finish: self,
            topInsetBits: Double(topInset == 0 ? 0 : topInset).bitPattern,
            heightBits: Double(height == 0 ? 0 : height).bitPattern
        )
        return Self.stopCache.withLock { cache in
            if let cached = cache[key] { return cached }
            let stops = blackStops(topInset: topInset, height: height).map {
                Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location)
            }
            cache.insert(stops, forKey: key)
            return stops
        }
    }
}

/// The desktop behind the island, as real glass. On macOS 26 this is AppKit's
/// Liquid Glass (`NSGlassEffectView`), which refracts and tints what lies
/// behind the window; earlier systems get the behind-window blur. SwiftUI's
/// own materials don't promise to reach behind a window, so this asks AppKit.
struct GlassBackdrop: View {
    var cornerRadius: CGFloat = 0
    /// Apple's clearer variant: more of the desktop shows through. Kept for
    /// small controls; big surfaces carrying text stay on the regular glass.
    var clear = false
    /// Optional subtle tint applied to macOS 26 `NSGlassEffectView`.
    var tintColor: NSColor? = nil

    var body: some View {
        if let wallpaper = GlassSnapshot.wallpaper {
            GlassSnapshotStandIn(wallpaper: wallpaper)
        } else {
            LiquidGlassView(cornerRadius: cornerRadius, clear: clear, tintColor: tintColor)
        }
    }
}

private struct LiquidGlassView: NSViewRepresentable {
    let cornerRadius: CGFloat
    let clear: Bool
    let tintColor: NSColor?

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.appearance = NSAppearance(named: .darkAqua)
            configure(view)
            return view
        }
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            configure(glass)
        } else {
            view.layer?.cornerRadius = cornerRadius
        }
    }

    @available(macOS 26.0, *)
    private func configure(_ view: NSGlassEffectView) {
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
        let style: NSGlassEffectView.Style = clear ? .clear : .regular
        if view.style != style { view.style = style }
        let resolvedTint = tintColor ?? NSColor(calibratedWhite: 0.02, alpha: 0.18)
        if view.tintColor != resolvedTint { view.tintColor = resolvedTint }
    }
}

/// Shared corner-focused refractive edge gradients for Liquid Glass panels, cards, and pills.
enum LiquidGlassRim {
    static func panel(highContrast: Bool = DroppyUI.increasedContrast) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(highContrast ? 0.72 : 0.44), location: 0),
                .init(color: .white.opacity(highContrast ? 0.36 : 0.10), location: 0.18),
                .init(color: .white.opacity(highContrast ? 0.28 : 0.04), location: 0.78),
                .init(color: .white.opacity(highContrast ? 0.56 : 0.24), location: 1),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func card(tint: Color? = nil, highlighted: Bool = false, highContrast: Bool = DroppyUI.increasedContrast) -> LinearGradient {
        if highlighted, let tint {
            return LinearGradient(
                stops: [
                    .init(color: tint.opacity(highContrast ? 0.78 : 0.54), location: 0),
                    .init(color: .white.opacity(highContrast ? 0.44 : 0.18), location: 0.34),
                    .init(color: tint.opacity(highContrast ? 0.48 : 0.26), location: 1),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(highContrast ? 0.58 : 0.28), location: 0),
                .init(color: .white.opacity(highContrast ? 0.28 : 0.06), location: 0.24),
                .init(color: .white.opacity(highContrast ? 0.24 : 0.03), location: 0.78),
                .init(color: .white.opacity(highContrast ? 0.44 : 0.14), location: 1),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func pill(tint: Color? = nil, highContrast: Bool = DroppyUI.increasedContrast) -> LinearGradient {
        if let tint {
            return LinearGradient(
                stops: [
                    .init(color: .white.opacity(highContrast ? 0.70 : 0.46), location: 0),
                    .init(color: tint.opacity(highContrast ? 0.72 : 0.46), location: 0.26),
                    .init(color: .white.opacity(highContrast ? 0.34 : 0.10), location: 0.65),
                    .init(color: tint.opacity(highContrast ? 0.54 : 0.32), location: 1),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(highContrast ? 0.64 : 0.40), location: 0),
                .init(color: .white.opacity(highContrast ? 0.32 : 0.09), location: 0.35),
                .init(color: .white.opacity(highContrast ? 0.28 : 0.05), location: 0.72),
                .init(color: .white.opacity(highContrast ? 0.48 : 0.22), location: 1),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Real macOS 26 Liquid Glass shell for floating windows (Menu Bar Popup,
/// Pulse Launcher, Floating Basket, Floating Player, Screenshot HUD). Uses
/// `NSGlassEffectView` behind a translucent obsidian optical veil with a curved
/// top-lip meniscus catchlight and corner-focused specular rim. Automatically
/// flattens under Reduce Transparency.
struct LiquidGlassPanelSurface: View {
    let cornerRadius: CGFloat
    var tint: Color? = nil
    var veilOpacity: Double = 0.36
    var opaqueFill: Color = DroppyUI.window
    var rimAccent: Color? = nil
    var rimLineWidth: CGFloat = 0.75

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    private var useGlass: Bool { !reduceTransparency && !snapshotReduceTransparency }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if useGlass {
                GlassBackdrop(cornerRadius: cornerRadius)
                shape.fill(DroppyUI.Palette.canvasBlack.opacity(max(0.28, veilOpacity - 0.06)))
                // Curved meniscus top-lip glint + delicate bottom caustic bounce (no body fog).
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.18), location: 0),
                            .init(color: .white.opacity(0.035), location: 0.04),
                            .init(color: .clear, location: 0.12),
                            .init(color: .clear, location: 0.90),
                            .init(color: .white.opacity(0.05), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                if let tint {
                    RadialGradient(
                        colors: [tint.opacity(0.11), .clear],
                        center: UnitPoint(x: 0.16, y: 0.04),
                        startRadius: 4,
                        endRadius: 300
                    )
                    .blendMode(.plusLighter)
                    RadialGradient(
                        colors: [tint.opacity(0.06), .clear],
                        center: UnitPoint(x: 0.88, y: 0.96),
                        startRadius: 4,
                        endRadius: 260
                    )
                    .blendMode(.plusLighter)
                }
            } else {
                shape.fill(opaqueFill)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                rimAccent.map { LiquidGlassRim.card(tint: $0, highlighted: true) }
                    ?? LiquidGlassRim.panel(),
                lineWidth: rimLineWidth
            )
        }
        .allowsHitTesting(false)
    }
}

/// Curved translucent Liquid Glass droplet capsule/pill for controls inside a
/// Liquid Glass shell: crisp upper meniscus catchlight, vibrant optional tint,
/// and corner-focused specular edge without nested `NSGlassEffectView` blowout.
struct LiquidGlassPillStyle<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive: Bool = true
    var darkVeil: Double = 0.22

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    private var useGlass: Bool { !reduceTransparency && !snapshotReduceTransparency }

    @ViewBuilder
    func body(content: Content) -> some View {
        if useGlass {
            content
                .background {
                    ZStack {
                        shape.fill(DroppyUI.Palette.canvasBlack.opacity(max(0.14, darkVeil - 0.04)))
                        if let tint {
                            shape.fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: tint.opacity(0.30), location: 0),
                                        .init(color: tint.opacity(0.16), location: 0.52),
                                        .init(color: tint.opacity(0.10), location: 1),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        } else {
                            shape.fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.13), location: 0),
                                        .init(color: Color.white.opacity(0.045), location: 0.45),
                                        .init(color: Color.white.opacity(0.02), location: 1),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        }
                        // Tight upper meniscus specular reflection (convex droplet highlight).
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .white.opacity(0.22), location: 0),
                                    .init(color: .white.opacity(0.04), location: 0.22),
                                    .init(color: .clear, location: 0.42),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .clipShape(shape)
                }
                .overlay {
                    shape.strokeBorder(LiquidGlassRim.pill(tint: tint), lineWidth: 0.65)
                        .allowsHitTesting(false)
                }
        } else {
            content
                .background {
                    shape.fill(tint.map { $0.opacity(0.24) } ?? DroppyUI.Palette.darkControl)
                }
                .overlay {
                    shape.strokeBorder(LiquidGlassRim.pill(tint: tint), lineWidth: 0.65)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func liquidGlassPill<S: InsettableShape>(
        in shape: S = Capsule(style: .continuous),
        tint: Color? = nil,
        interactive: Bool = true,
        darkVeil: Double = 0.22
    ) -> some View {
        modifier(LiquidGlassPillStyle(shape: shape, tint: tint, interactive: interactive, darkVeil: darkVeil))
    }
}

/// Design review only. Offscreen snapshots can't see behind a window, so with
/// `DROPPY_SNAPSHOT_WALLPAPER` set the renderer lays that picture under every
/// page and each glass surface draws the same picture blurred and dimmed at
/// its own position. An approximation of the real glass, not a capture of it.
@MainActor
enum GlassSnapshot {
    static var wallpaper: NSImage?
    static var canvas: CGSize = .zero
}

struct GlassSnapshotStandIn: View {
    let wallpaper: NSImage

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            Image(nsImage: wallpaper)
                .resizable()
                .scaledToFill()
                .frame(width: GlassSnapshot.canvas.width, height: GlassSnapshot.canvas.height, alignment: .top)
                .clipped()
                .offset(x: -frame.minX, y: -frame.minY)
                // Already frosted by the renderer (Core Image); a crisp dark
                // glass tint lets vibrant refracted desktop colour glow cleanly.
                .overlay(Color.black.opacity(0.17))
        }
        .clipped()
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(finish: IslandFinish, cornerRadius: CGFloat, tint: Color? = nil, artwork: NSImage? = nil) {
        self.finish = finish
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.artwork = artwork
    }

    private var effectiveFinish: IslandFinish {
        if reduceTransparency, finish == .dynamicGlass || finish == .liquid {
            return .dynamic
        }
        return finish
    }

    var body: some View {
        // Charcoal (the default) and Black are flat, crisp surfaces. Only Liquid
        // Glass keeps the frosted blend, which also picks up the wallpaper
        // (and falls back to opaque Charcoal under Reduce Transparency).
        switch effectiveFinish {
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
                // pure black at the notch, luminous frosted liquid glass toward the lower edge.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(finish == .liquid ? 0.64 : 0.36)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.18),
                                .init(color: .black.opacity(0.62), location: 0.56),
                                .init(color: .black, location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }

                // Specular top bevel sheen + subtle bottom glass refraction lift.
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(finish == .liquid ? 0.085 : 0.045), location: 0),
                        .init(color: .clear, location: 0.28),
                        .init(color: .clear, location: 0.72),
                        .init(color: .white.opacity(finish == .liquid ? 0.065 : 0.035), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [(tint ?? DroppyUI.accent).opacity(artwork == nil ? 0.06 : 0.10), .clear],
                    center: UnitPoint(x: 0.86, y: 1.08),
                    startRadius: 0,
                    endRadius: 340
                )
                .blendMode(.plusLighter)

                if let tint {
                    RadialGradient(
                        // Without album art the accent is only a hint; the
                        // stronger wash is kept for the Music tab's artwork.
                        colors: [tint.opacity(artwork == nil ? 0.10 : 0.16), .clear],
                        center: UnitPoint(x: 0.12, y: 1.12),
                        startRadius: 0,
                        endRadius: 420
                    )
                    .blendMode(.plusLighter)

                    LinearGradient(
                        colors: [.clear, tint.opacity(artwork == nil ? 0.025 : 0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

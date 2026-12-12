import AppKit
import SwiftUI

/// Review-only override for Reduce Transparency. Production leaves this unset
/// and reads the real accessibility environment; the isolated glass fixture can
/// inject `true` without changing the owner's system accessibility settings.
struct CommandCenterReduceTransparencyOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    var commandCenterReduceTransparencyOverride: Bool? {
        get { self[CommandCenterReduceTransparencyOverrideKey.self] }
        set { self[CommandCenterReduceTransparencyOverrideKey.self] = newValue }
    }
}

struct CommandCenterContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The board's own keyboard-focus ring, applied inside a control's label so
/// `isFocused` describes that control. The system focus effect is deliberately
/// left enabled underneath: if a macOS build does not publish the environment
/// value into a custom label, full-keyboard-access users still get a ring.
struct CommandCenterFocusRing: ViewModifier {
    var tint: Color
    var radius: CGFloat = 8

    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(tint.opacity(isFocused ? 0.9 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }
}

/// One continuous pinned canopy over the scrolling tiles. Native glass is used
/// only where macOS 26 provides it; older systems get a material canopy with
/// exactly the same layout, and Reduce Transparency (or the user's opt-out)
/// gets the solid canopy applied by `pinnedChrome` so moving content never
/// shows through.
@MainActor
struct CommandCenterPinnedChrome: ViewModifier {
    let surface: CommandCenterChromeSurface

    @ViewBuilder
    func body(content: Content) -> some View {
        switch surface {
        case .nativeGlass:
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            } else {
                materialStrip(content)
            }
        case .material:
            materialStrip(content)
        case .solid:
            content
        }
    }

    @ViewBuilder
    private func materialStrip<Content: View>(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
    }
}

/// Deterministic dissolve of the scrolling tiles inside the pinned chrome
/// zone. The mask is fixed to the viewport rather than the content, so tiles
/// ghost out as they travel under the glass and return to full opacity before
/// they exit the canopy — no legible text ever overlaps the pinned controls,
/// on every supported macOS, while enough shape remains for the translucent
/// surface to refract the motion. Solid chrome omits the mask entirely: its
/// canopy is opaque, so the compositing pass would be pure cost.
struct CommandCenterScrollFadeMask: ViewModifier {
    let surface: CommandCenterChromeSurface

    @ViewBuilder
    func body(content: Content) -> some View {
        if CommandCenterScrollFade.applies(to: surface) {
            content.mask(fadeMask)
        } else {
            content
        }
    }

    private var fadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: CommandCenterScrollFade.stops.map {
                    Gradient.Stop(color: Color(white: 1, opacity: $0.opacity), location: $0.location)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: CommandCenterScrollFade.height)
            Color(white: 1, opacity: 1)
        }
        .frame(maxHeight: .infinity)
    }
}

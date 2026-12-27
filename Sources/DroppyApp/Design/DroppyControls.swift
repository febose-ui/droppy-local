import AppKit
import SwiftUI

// MARK: - Controls

struct DroppyButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency
    enum Kind { case primary, glass, ghost }

    var kind: Kind = .glass
    var compact = false

    private var useGlass: Bool { !reduceTransparency && !snapshotReduceTransparency }

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        let label = configuration.label
            .font(DroppyUI.font(compact ? 11.5 : 12.5, .semibold))
            .foregroundStyle(kind == .primary ? Color.white : DroppyUI.text)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 6 : 9)

        Group {
            if kind == .glass, useGlass {
                label.liquidGlassPill(in: shape, interactive: true, darkVeil: 0.16)
            } else {
                label
                    .background {
                        shape.fill(background)
                            .overlay {
                                if kind == .primary {
                                    shape.fill(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.22), Color.clear],
                                            startPoint: .top,
                                            endPoint: .center
                                        )
                                    )
                                }
                            }
                    }
                    .overlay {
                        shape.strokeBorder(
                            kind == .primary
                                ? AnyShapeStyle(LiquidGlassRim.pill())
                                : AnyShapeStyle(DroppyUI.strokeStrong),
                            lineWidth: kind == .primary ? 0.75 : 1
                        )
                    }
            }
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

/// A compact switch in Droppy's own type, rather than the system control.
struct DroppySwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8)) {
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
                Image(systemName: icon).font(DroppyUI.systemFont(.s8, weight: .bold))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                .white.opacity(hovering ? hover : base),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { entering in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = entering }
            }
    }
}

/// A hover wash for buttons that draw their own surface: a faint white layer
/// fades in over the label. `radius: 99` renders as a circle or capsule.
struct HoverSheen: ViewModifier {
    var radius: CGFloat
    var amount: Double = 0.055
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.white.opacity(hovering ? amount : 0))
                    .allowsHitTesting(false)
            }
            .onHover { entering in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = entering }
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

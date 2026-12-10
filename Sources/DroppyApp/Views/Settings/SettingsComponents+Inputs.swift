import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SSliderRow: View {
    let title: String
    var help: String?
    let range: ClosedRange<Double>
    var step: Double?
    var snap: Double?
    var trackWidth: CGFloat = 307
    let value: (Double) -> String
    var chip = true
    @AppStorage private var current: Double

    /// `step` draws tick marks; `snap` rounds the value without them.
    init(_ title: String, key: String, range: ClosedRange<Double>, initial: Double, step: Double? = nil, snap: Double? = nil, help: String? = nil, trackWidth: CGFloat = 307, chip: Bool = true, value: @escaping (Double) -> String) {
        self.title = title
        self.help = help
        self.range = range
        self.step = step
        self.snap = snap
        self.trackWidth = trackWidth
        self.chip = chip
        self.value = value
        _current = AppStorage(wrappedValue: initial, SettingsKey.storageKey(key), store: .droppy)
    }

    private func snapped(_ raw: Double) -> Double {
        guard let snap else { return raw }
        return (raw / snap).rounded() * snap
    }

    var body: some View {
        SRow(title: title, help: help, height: 41) {
            HStack(spacing: 10) {
                Group {
                    if let step {
                        Slider(value: $current, in: range, step: step)
                    } else {
                        Slider(value: Binding(
                            get: { current },
                            set: { current = snapped($0) }
                        ), in: range)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: trackWidth)
                // The row's title is drawn beside the slider; a labels-hidden
                // slider has no AX name of its own.
                .accessibilityLabel(title)
                .accessibilityValue(value(current))

                if chip {
                    Text(value(current))
                        .font(DroppyUI.emphasisFont())
                        .fixedSize()
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: 26)
                        .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Text(value(current))
                        .font(DroppyUI.emphasisFont())
                        .fixedSize()
                        .foregroundStyle(SettingsMetrics.secondary)
                }
            }
        }
    }
}

struct SSpeedRow: View {
    let title: String
    var help: String?
    @AppStorage private var speed: Int
    private let symbols = ["tortoise.fill", "figure.walk", "hare.fill", "bird.fill"]

    init(_ title: String, key: String, help: String? = nil) {
        self.title = title
        self.help = help
        _speed = AppStorage(wrappedValue: 1, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        SRow(title: title, help: help, height: 37) {
            HStack(spacing: 2) {
                ForEach(symbols.indices, id: \.self) { index in
                    Button {
                        speed = index
                    } label: {
                        Image(systemName: symbols[index])
                            .font(DroppyUI.emphasisFont())
                            .frame(width: 30, height: 22)
                            .foregroundStyle(.white)
                            .background(speed == index ? DroppyUI.Palette.speedBlue : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(IslandAccessibility.speedLabel(index: index))
                    .accessibilityAddTraits(speed == index ? .isSelected : [])
                }
            }
            .background(SettingsMetrics.chip.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

/// Icon, title, subtitle and a chevron: rows that lead to another page.
/// Rows with neither a route nor an action are not drawn.
struct SLinkRow: View {
    let title: String
    let subtitle: String
    var route: SettingsRoute?
    var iconRoute: SettingsRoute?
    var action: (() -> Void)?
    @EnvironmentObject private var model: SettingsModel

    @ViewBuilder
    var body: some View {
        if action != nil || route != nil { row }
    }

    private var row: some View {
        VStack(spacing: 0) {
            SRowSeparator()
            Button {
                if let action { action() } else if let route { model.go(route) }
            } label: {
                HStack(spacing: 12) {
                    if let iconRoute { SettingsTile(route: iconRoute, size: 28) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(DroppyUI.emphasisFont(iconRoute == nil ? .regular : .medium))
                        Text(subtitle).font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .padding(.trailing, DroppyUI.Space.xxs)
                }
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 51)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Thumbnail choices such as "Open settings" and "Hide".
struct SThumbChoice: Identifiable {
    let id: String
    let notch: AnyView
}

struct SThumbRow: View {
    let title: String
    var help: String?
    let choices: [SThumbChoice]
    var thumbWidth: CGFloat = 104
    var thumbHeight: CGFloat = 50
    @AppStorage private var selection: String

    init(_ title: String, key: String, selected: String, help: String? = nil, thumbWidth: CGFloat = 104, thumbHeight: CGFloat = 50, choices: [SThumbChoice]) {
        self.title = title
        self.help = help
        self.choices = choices
        self.thumbWidth = thumbWidth
        self.thumbHeight = thumbHeight
        _selection = AppStorage(wrappedValue: selected, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        VStack(spacing: 0) {
            SRowSeparator()
            HStack(alignment: .top) {
                HStack(spacing: 7) {
                    Text(title).font(DroppyUI.emphasisFont())
                    if let help { SInfo(help: help) }
                }
                .padding(.top, DroppyUI.Space.m)
                Spacer()
                HStack(spacing: 11) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        Button {
                            selection = choice.id
                        } label: {
                            VStack(spacing: 5) {
                                CloudBanner(width: thumbWidth, height: thumbHeight, seed: 11 + index, radius: 8) { choice.notch }
                                    .padding(DroppyUI.Space.xxs)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                                            .strokeBorder(selection == choice.id ? DroppyUI.Palette.selectionBlue : .clear, lineWidth: 2.5)
                                    }
                                Text(L10n.s(choice.id))
                                    .font(DroppyUI.bodyFont(selection == choice.id ? .semibold : .regular))
                                    .foregroundStyle(selection == choice.id ? .white : SettingsMetrics.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == choice.id ? .isSelected : [])
                    }
                }
                .padding(.vertical, 9)
            }
            .padding(.horizontal, DroppyUI.Space.m)
        }
    }
}

/// A row that is just a label over a preview.
struct SBlockRow<Content: View>: View {
    let title: String
    var help: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SRowSeparator()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Text(title).font(DroppyUI.emphasisFont())
                    if let help { SInfo(help: help) }
                }
                content()
            }
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.top, DroppyUI.Space.m)
            .padding(.bottom, DroppyUI.Space.m)
        }
    }
}

struct SToast: View {
    let text: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    var body: some View {
        Text(text)
            .font(DroppyUI.emphasisFont(.medium))
            .padding(.horizontal, DroppyUI.Space.l)
            .frame(height: 30)
            // Reduce Transparency: a solid chip instead of the frosted material.
            .background {
                if reduceTransparency || snapshotReduceTransparency {
                    Capsule().fill(DroppyUI.Palette.darkControl)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
            .clipShape(Capsule())
            // A toast appears without focus, so VoiceOver would never reach it.
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

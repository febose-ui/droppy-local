import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// "Add app…" with the chosen apps listed above it. Empty, it is only the
/// button, as in the recording.
struct SAppList: View {
    @AppStorage private var stored: String

    init(key: String) {
        _stored = AppStorage(wrappedValue: "", key, store: .droppy)
    }

    private var apps: [String] {
        stored.split(separator: "\n").map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if !apps.isEmpty {
                SCard {
                    ForEach(apps, id: \.self) { id in
                        SRow(title: name(of: id), tile: AnyView(icon(of: id))) {
                            Button { remove(id) } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(SettingsMetrics.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(IslandAccessibility.removeItem(kind: L10n.s("app"), name: name(of: id)))
                            .help(L10n.f("Remove %@", name(of: id)))
                        }
                    }
                }
            }
            SLooseButton(title: L10n.s("Add app…"), action: choose)
        }
    }

    private func location(of id: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    private func name(of id: String) -> String {
        location(of: id).map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }

    @ViewBuilder
    private func icon(of id: String) -> some View {
        if let path = location(of: id)?.path {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 20, height: 20)
        }
    }

    private func remove(_ id: String) {
        stored = apps.filter { $0 != id }.joined(separator: "\n")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L10n.s("Add")
        panel.begin { response in
            guard response == .OK else { return }
            let chosen = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            var list = apps
            for id in chosen where !list.contains(id) { list.append(id) }
            stored = list.joined(separator: "\n")
        }
    }
}

/// A list of folders, kept one path per line.
struct SFolderList: View {
    @AppStorage private var stored: String

    init(key: String) {
        _stored = AppStorage(wrappedValue: "", key, store: .droppy)
    }

    private var folders: [String] { stored.split(separator: "\n").map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if !folders.isEmpty {
                SCard {
                    ForEach(folders, id: \.self) { path in
                        SRow(title: FileManager.default.displayName(atPath: path), tile: AnyView(icon(path))) {
                            Button { stored = folders.filter { $0 != path }.joined(separator: "\n") } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(SettingsMetrics.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(IslandAccessibility.removeItem(kind: L10n.s("folder"), name: FileManager.default.displayName(atPath: path)))
                            .help(L10n.s("Remove folder"))
                        }
                    }
                }
            }
            SLooseButton(title: L10n.s("Add folder…"), action: choose)
        }
    }

    private func icon(_ path: String) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.s("Add")
        panel.begin { response in
            guard response == .OK else { return }
            var list = folders
            for url in panel.urls where !list.contains(url.path) { list.append(url.path) }
            stored = list.joined(separator: "\n")
        }
    }
}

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
                        Slider(value: $current, in: range, step: step) {
                            Text(title)
                        }
                        .accessibilityValue(value(current))
                    } else {
                        Slider(value: Binding(
                            get: { current },
                            set: { current = snapped($0) }
                        ), in: range) {
                            Text(title)
                        }
                        .accessibilityValue(value(current))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: trackWidth)

                if chip {
                    Text(value(current))
                        .font(DroppyUI.emphasisFont())
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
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
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    let title: String
    var help: String?
    @AppStorage private var speed: Int
    private let symbols = ["tortoise.fill", "figure.walk", "hare.fill", "bird.fill"]
    private let segmentRadius: CGFloat = 5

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
                            .font(DroppyUI.systemFont(.s12))
                            .frame(width: 30, height: 22)
                            .foregroundStyle(.white)
                            .background(speed == index ? DroppyUI.Palette.speedBlue : .clear, in: RoundedRectangle(cornerRadius: segmentRadius, style: .continuous))
                            .overlay {
                                if speed == index && differentiateWithoutColor {
                                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                                        .strokeBorder(SettingsMetrics.secondary, lineWidth: 1)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(IslandAccessibility.speedLabel(index: index))
                    .accessibilityAddTraits(speed == index ? .isSelected : [])
                }
            }
            .background(SettingsMetrics.chip.opacity(DroppyUI.Opacity.a70), in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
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
                        Text(title)
                            .font(DroppyUI.emphasisFont(iconRoute == nil ? .regular : .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(title)
                        Text(subtitle)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(subtitle)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DroppyUI.systemFont(.s10, weight: .semibold))
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .padding(.trailing, 2)
                }
                .padding(.horizontal, 10)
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
                    Text(title)
                        .font(DroppyUI.emphasisFont())
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(title)
                    if let help { SInfo(help: help) }
                }
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
                HStack(spacing: 11) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        Button {
                            selection = choice.id
                        } label: {
                            VStack(spacing: 5) {
                                CloudBanner(width: thumbWidth, height: thumbHeight, seed: 11 + index, radius: 8) { choice.notch }
                                    .padding(2)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                                            .strokeBorder(selection == choice.id ? DroppyUI.Palette.selectionBlue : .clear, lineWidth: 2.5)
                                    }
                                Text(L10n.s(choice.id))
                                    .font(DroppyUI.bodyFont(selection == choice.id ? .semibold : .regular))
                                    .foregroundStyle(selection == choice.id ? .white : SettingsMetrics.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(L10n.s(choice.id))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == choice.id ? .isSelected : [])
                    }
                }
                .padding(.vertical, 9)
            }
            .padding(.horizontal, 10)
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
                    Text(title)
                        .font(DroppyUI.emphasisFont())
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(title)
                    if let help { SInfo(help: help) }
                }
                content()
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
    }
}

struct SToast: View {
    let text: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(text)
            .font(DroppyUI.emphasisFont(.medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
            .padding(.horizontal, 14)
            .frame(height: 30)
            // Reduce Transparency: a solid chip instead of the frosted material.
            .background {
                if reduceTransparency {
                    Capsule().fill(DroppyUI.Palette.darkControl)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay { Capsule().strokeBorder(Color.white.opacity(DroppyUI.Opacity.a12), lineWidth: 1) }
            .clipShape(Capsule())
            // A toast appears without focus, so VoiceOver would never reach it.
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

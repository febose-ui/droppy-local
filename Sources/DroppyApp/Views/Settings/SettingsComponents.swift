import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsMetrics {
    static let contentWidth: CGFloat = 704
    static let innerWidth: CGFloat = 684
    // Sampled from the recording.
    static let backgroundRGB: UInt32 = 0x181818
    static let background = Color(hex: backgroundRGB)
    static let card = DroppyUI.Palette.settingsCard
    static let separator = Color.white.opacity(0.06)
    static let chip = DroppyUI.Palette.settingsChip
    static let secondaryOpacity: Double = 0.55
    static let tertiaryOpacity: Double = 0.5
    static let secondary = Color.white.opacity(secondaryOpacity)
    static let tertiary = Color.white.opacity(tertiaryOpacity)
    static let cardRadius: CGFloat = 12
    static let chipRadius: CGFloat = 7
}

// MARK: - Page shells

struct SPage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content() }
                // Cap at the 704pt column but let it shrink with the detail
                // column instead of clipping when the sidebar is wide.
                .frame(maxWidth: SettingsMetrics.contentWidth)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A page whose preview banner stays put while the rows scroll under it.
struct SPinnedPage<Banner: View, Content: View>: View {
    let caption: String
    @ViewBuilder var banner: () -> Banner
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    content()
                        .padding(.bottom, DroppyUI.Space.xxl)
                } header: {
                    VStack(spacing: 9) {
                        banner()
                        Text(caption)
                            .font(DroppyUI.emphasisFont(.medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                    .padding(.bottom, DroppyUI.Space.sm)
                    .background(SettingsMetrics.background)
                }
            }
            .frame(maxWidth: SettingsMetrics.contentWidth)
            .padding(.top, 20)
            .frame(maxWidth: .infinity)
        }
    }
}

struct SHero: View {
    let route: SettingsRoute
    let subtitle: String
    var help: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTile(route: route, size: 64)
            Text(route.localizedTitle)
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 13)
            HStack(spacing: 5) {
                Text(subtitle)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let help { SInfo(help: help) }
            }
            .font(DroppyUI.emphasisFont())
            .foregroundStyle(SettingsMetrics.secondary)
            .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, 60)
    }
}

// MARK: - Sections and cards

struct SSection<Content: View>: View {
    var title: String?
    var subtitle: String?
    var trailingSpace: CGFloat = 29
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.emphasisFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
            }
            content()
        }
        .padding(.bottom, trailingSpace)
    }
}

/// Rows draw a hairline along their top edge; the card clips the first one.
struct SCard<Content: View>: View {
    var bottomGap: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity)
            .padding(.top, -1)
            .background(SettingsMetrics.card)
            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
            .padding(.bottom, bottomGap)
    }
}

/// A plain, honest note for a page whose controls are kept but not wired to a
/// reader yet (see `ComingLater`). Deliberately not a control: it says clearly
/// that the feature isn't available in this build.
struct SComingLaterNotice: View {
    let notice: ComingLater.Notice

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(DroppyUI.titleFont())
                .foregroundStyle(DroppyUI.caution)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.s(notice.title))
                    .font(DroppyUI.emphasisFont(.semibold))
                Text(L10n.s(notice.detail))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DroppyUI.Space.ml)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@. %@", notice.title, notice.detail))
    }
}

/// A compact empty-results card for searchable Settings pages. Static
/// preference panes do not need artificial load/error machinery, but a search
/// that filters everything away still explains itself and offers the way back.
struct SettingsEmptyResults: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.font(18, .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
            Text(title)
                .font(DroppyUI.emphasisFont(.semibold))
            Text(subtitle)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
            Button(actionTitle, action: action)
                .buttonStyle(.plain)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.info)
                .padding(.horizontal, DroppyUI.Space.ml)
                .frame(height: 24)
                .background(DroppyUI.info.opacity(0.14), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, DroppyUI.Space.xl)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Rows

struct SInfo: View {
    let help: String

    var body: some View {
        Image(systemName: "info.circle.fill")
            .font(DroppyUI.bodyFont())
            .foregroundStyle(SettingsMetrics.tertiary)
            .help(help)
            .accessibilityLabel(L10n.s("More information"))
            .accessibilityHint(help)
    }
}

struct SRowSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SettingsMetrics.separator)
            .frame(height: 1)
            .padding(.horizontal, 10)
            .accessibilityHidden(true)
    }
}

struct SRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var help: String?
    var symbol: String?
    var tile: AnyView?
    var height: CGFloat?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            SRowSeparator()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        if let symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .frame(width: 15)
                                .accessibilityHidden(true)
                        }
                        if let tile { tile }
                        Text(title)
                            .font(.system(size: 13))
                            // Rows keep a fixed rhythm, so a title that cannot
                            // fit truncates instead of wrapping under the clip.
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(title)
                        if let help { SInfo(help: help) }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing()
                    // Controls keep their intrinsic width; long titles truncate.
                    .layoutPriority(1)
            }
            .padding(.horizontal, 10)
            // Explicit heights are minimums so a wrapped subtitle grows the
            // row instead of being clipped by it.
            .frame(minHeight: height ?? (subtitle == nil ? 36 : 52))
        }
    }
}

/// System switch, at the size the recording shows.
struct SSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
    }
}

struct SToggleRow: View {
    let title: String
    var subtitle: String?
    var help: String?
    var symbol: String?
    var tile: AnyView?
    @AppStorage private var isOn: Bool

    init(_ title: String, key: String, on: Bool = false, subtitle: String? = nil, help: String? = nil, symbol: String? = nil, tile: AnyView? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.help = help
        self.symbol = symbol
        self.tile = tile
        _isOn = AppStorage(wrappedValue: on, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        SRow(title: title, subtitle: subtitle, help: help, symbol: symbol, tile: tile) {
            // The title sits in an adjacent Text, so the switch carries the
            // same label for VoiceOver.
            SSwitch(isOn: $isOn)
                .accessibilityLabel(title)
        }
    }
}

struct SCheck: View {
    let title: String
    @AppStorage private var isOn: Bool

    init(_ title: String, key: String, on: Bool = false) {
        self.title = title
        _isOn = AppStorage(wrappedValue: on, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 13))
    }
}

struct SMenu: View {
    let options: [String]
    var symbols: [String: String] = [:]
    @AppStorage private var selection: String

    init(key: String, options: [String], selected: String, symbols: [String: String] = [:]) {
        self.options = options
        self.symbols = symbols
        _selection = AppStorage(wrappedValue: selected, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(L10n.s(option)) { selection = option }
            }
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    if let symbol = symbols[selection] {
                        Image(systemName: symbol).font(.system(size: 11))
                    }
                    Text(L10n.s(selection))
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 220, alignment: .trailing)
                        .help(L10n.s(selection))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 18, height: 18)
                    .background(SettingsMetrics.chip, in: Circle())
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct SMenuRow: View {
    let title: String
    var help: String?
    let key: String
    let options: [String]
    let selected: String
    var symbols: [String: String] = [:]

    var body: some View {
        SRow(title: title, help: help) {
            SMenu(key: key, options: options, selected: selected, symbols: symbols)
        }
    }
}

struct SFlatButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .regular))
            .foregroundStyle(.white)
            .padding(.horizontal, prominent ? 14 : 12)
            .frame(height: prominent ? 26 : 25)
            .background(
                prominent ? Color(hex: "#1070FD") : SettingsMetrics.chip,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SSetUp: View {
    @EnvironmentObject private var model: SettingsModel
    var label = L10n.s("Set up")
    var name = "Set up"
    var chevron = true
    var action: (() -> Void)?

    init(label: String = L10n.s("Set up"), name: String = "Set up", chevron: Bool = true, action: (() -> Void)? = nil) {
        self.label = label
        self.name = name
        self.chevron = chevron
        self.action = action
    }

    /// A button with nothing behind it is not drawn at all, rather than
    /// offering a click that does nothing.
    @ViewBuilder
    var body: some View {
        if let action { button(action) }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 7) {
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 260, alignment: .trailing)
                    .help(label)
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                }
            }
        }
        .buttonStyle(SFlatButtonStyle())
    }
}

struct SButtonRow: View {
    let title: String
    var help: String?
    let button: String
    var chevron = false
    var action: (() -> Void)?

    var body: some View {
        SRow(title: title, help: help, height: 40) {
            SSetUp(label: button, name: title, chevron: chevron, action: action)
                .accessibilityLabel(button)
                .accessibilityHint(title)
        }
    }
}

/// A right-aligned action sitting outside any card.
struct SLooseButton: View {
    let title: String
    var action: (() -> Void)?

    var body: some View {
        HStack {
            Spacer()
            SSetUp(label: title, name: title, chevron: false, action: action)
        }
    }
}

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
                .accessibilityLabel(title)
                .accessibilityValue(value(current))

                if chip {
                    Text(value(current))
                        .font(.system(size: 13))
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Text(value(current))
                        .font(.system(size: 13))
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
                            .font(.system(size: 12))
                            .frame(width: 30, height: 22)
                            .foregroundStyle(.white)
                            .background(speed == index ? Color(hex: "#0A6CE8") : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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
                        Text(title)
                            .font(.system(size: 13, weight: iconRoute == nil ? .regular : .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(title)
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(subtitle)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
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
                        .font(.system(size: 13))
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
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selection == choice.id ? Color(hex: "#0A84FF") : .clear, lineWidth: 2.5)
                                    }
                                Text(L10n.s(choice.id))
                                    .font(.system(size: 11, weight: selection == choice.id ? .semibold : .regular))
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
                        .font(.system(size: 13))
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
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
            .padding(.horizontal, 14)
            .frame(height: 30)
            // Reduce Transparency: a solid chip instead of the frosted material.
            .background {
                if reduceTransparency {
                    Capsule().fill(Color(hex: "#1C1C1E"))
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

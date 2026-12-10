import SwiftUI

struct DropletStorePane: View {    enum Filter: String, CaseIterable, Identifiable {
        case all = "All droplets"
        case droppy = "By Droppy"
        case community = "Community"
        var id: String { rawValue }
    }

    @EnvironmentObject private var model: SettingsModel
    @State private var selectedDetail: DropletDetail?
    let onScroll: (CGFloat) -> Void

    private var visible: [DropletItem] {
        let query = model.storeQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = DropletCatalog.all.filter { item in
            switch model.storeFilter {
            case .all: true
            case .droppy: item.author == .droppy
            case .community: item.author != .droppy
            }
        }.filter {
            query.isEmpty || $0.name.lowercased().contains(query) || $0.blurb.lowercased().contains(query)
        }
        switch model.storeSort {
        case .popular: return list
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func count(_ filter: Filter) -> Int {
        switch filter {
        case .all: DropletCatalog.all.count
        case .droppy: DropletCatalog.all.filter { $0.author == .droppy }.count
        case .community: DropletCatalog.all.filter { $0.author != .droppy }.count
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    Color.clear.preference(key: StoreScrollKey.self, value: proxy.frame(in: .named("store")).minY)
                }
                .frame(height: 0)

                hero
                if visible.isEmpty {
                    SettingsEmptyResults(
                        title: L10n.s("No droplets found"),
                        subtitle: L10n.s("Nothing matches this search and filter."),
                        actionTitle: L10n.s("Show all droplets"),
                        action: {
                            model.storeQuery = ""
                            model.storeFilter = .all
                        }
                    )
                    .padding(.top, DroppyUI.Space.l)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { DropletRow(item: $0) { selectedDetail = $0 } }
                    }
                    .padding(.top, DroppyUI.Space.l)
                }

            }
            .frame(maxWidth: 903)
            .padding(.top, DroppyUI.Space.xl)
            .padding(.bottom, DroppyUI.Space.xxl)
            .padding(.horizontal, DroppyUI.Space.xxl)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "store")
        .onPreferenceChange(StoreScrollKey.self) { onScroll($0) }
        .sheet(item: $selectedDetail) { detail in
            DropletDetailSheet(detail: detail)
        }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            SettingsTile(route: .store, size: 64)
            Text(L10n.s("Droplet Store")).font(DroppyUI.font(24, .bold)).padding(.top, 13)
            Text(L10n.s("Pick the extras you want. Skip the rest."))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .padding(.top, 5)
            HStack(spacing: 0) {
                ForEach(Filter.allCases) { item in
                    Button {
                        model.storeFilter = item
                    } label: {
                        HStack(spacing: 6) {
                            Text(L10n.s(item.rawValue)).font(DroppyUI.emphasisFont(.medium))
                            Text("\(count(item))").font(DroppyUI.emphasisFont(.medium))
                                .foregroundStyle(DroppyUI.whiteForeground(0.8))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: 24)
                        .background(model.storeFilter == item ? DroppyUI.Palette.prominentBlue : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(SettingsMetrics.chip.opacity(0.75), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.top, 18)
        }
    }
}

private struct StoreScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Store-row geometry that follows Dynamic Type. At the default scale a blurb
/// is one line and the "New" chip is 15pt; at accessibility type the blurb
/// takes a second line and the chip grows so its caption cannot clip.
enum DropletStoreLayout {
    static func blurbLineLimit(scale: CGFloat = DroppyUI.typeScale) -> Int {
        DroppyUI.isLargeType(scale: scale) ? 2 : 1
    }

    static func newChipHeight(scale: CGFloat = DroppyUI.typeScale) -> CGFloat {
        15 * scale
    }
}

private struct DropletRow: View {
    let item: DropletItem
    var onDetail: (DropletDetail) -> Void
    @EnvironmentObject private var model: SettingsModel
    @State private var hovering = false
    /// The on/off state for a `.toggle` row, live from its settings key.
    @StateObject private var installState: DropletToggleState

    init(item: DropletItem, onDetail: @escaping (DropletDetail) -> Void = { _ in }) {
        self.item = item
        self.onDetail = onDetail
        var key: String?
        if case .toggle(let toggleKey, _) = item.availability {
            key = toggleKey
        }
        _installState = StateObject(wrappedValue: DropletToggleState(key: key))
    }

    /// "Coming later" rows are shown, not offered; they render like
    /// `.unavailable` but carry the real reason instead of "Not in this build".
    private var notOfferedReason: String? {
        switch item.availability {
        case .unavailable: L10n.s("Not in this build")
        case .comingLater(let reason): reason
        default: nil
        }
    }

    private var isInstalled: Bool {
        switch item.availability {
        case .page, .pane: true
        case .toggle: installState.on
        case .detail, .comingLater, .unavailable: false
        }
    }

    private var isDetail: Bool {
        if case .detail = item.availability { return true }
        return false
    }

    private var actionLabel: String {
        switch item.availability {
        case .page, .pane: L10n.s("Open")
        case .toggle: isInstalled ? L10n.s("Remove") : L10n.s("Install")
        case .detail: L10n.s("Details")
        case .comingLater, .unavailable: ""
        }
    }

    private func open() {
        switch item.availability {
        case .page(let tab):
            model.openIsland(tab)
        case .pane(let route):
            model.go(route)
        case .toggle(_, let note):
            installState.set(!installState.on)
            model.show(installState.on
                       ? L10n.f("%@ installed. %@.", item.name, note)
                       : L10n.f("%@ removed", item.name))
        case .detail(let detail):
            onDetail(detail)
        case .comingLater, .unavailable:
            break
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                SettingsTile(symbol: item.symbol, colors: item.colors, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) {
                        Text(item.name).font(DroppyUI.emphasisFont(.semibold))
                        if item.isNew {
                            Text(L10n.s("New"))
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .padding(.horizontal, DroppyUI.Space.s)
                                .frame(minHeight: DropletStoreLayout.newChipHeight())
                                .background(SettingsMetrics.chip, in: Capsule())
                        }
                    }
                    Text(item.blurb)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                        // A store blurb is one line at the default scale; at
                        // accessibility type it takes a second line rather than
                        // cutting "Mute and share without leaving y…".
                        .lineLimit(DropletStoreLayout.blurbLineLimit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                authorBadge
                Image(systemName: item.kind.symbol)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .frame(width: 14)
                HStack(spacing: 4) {
                    if let reason = notOfferedReason {
                        Text(reason)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(SettingsMetrics.tertiary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 220, alignment: .trailing)
                    } else {
                        Image(systemName: isInstalled ? "checkmark.circle.fill" : isDetail ? "info.circle" : "arrow.down.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(isInstalled ? DroppyUI.Palette.positiveGreen : DroppyUI.Palette.updateOrange)
                        Text(actionLabel)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .opacity(notOfferedReason != nil ? 0 : 1)
            }
            .opacity(notOfferedReason != nil ? 0.55 : 1)
            .padding(.leading, DroppyUI.Space.sm)
            .padding(.trailing, DroppyUI.Space.sm)
            .frame(height: 48)
            .background(hovering ? Color.white.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(notOfferedReason != nil)
        .onHover { hovering = $0 && notOfferedReason == nil }
    }

    @ViewBuilder
    private var authorBadge: some View {
        switch item.author {
        case .droppy:
            Image(systemName: "drop.fill")
                .font(DroppyUI.captionFont())
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(DroppyUI.Palette.storeBadgeIndigo, in: Circle())
        case .community(let letter):
            Text(letter)
                .font(DroppyUI.captionFont(.bold))
                .foregroundStyle(SettingsMetrics.secondary)
                .frame(width: 15, height: 15)
                .background(SettingsMetrics.chip, in: Circle())
        }
    }
}

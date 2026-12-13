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
                LazyVStack(spacing: 2) {
                    ForEach(visible) { DropletRow(item: $0) { selectedDetail = $0 } }
                }
                .padding(.top, 14)
                if visible.isEmpty {
                    emptyResults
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
                .accessibilityHidden(true)
            Text(L10n.s("Droplet Store"))
                .font(DroppyUI.font(24, .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 13)
            Text(L10n.s("Pick the extras you want. Skip the rest."))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            HStack(spacing: 0) {
                ForEach(Filter.allCases) { item in
                    Button {
                        model.storeFilter = item
                    } label: {
                        HStack(spacing: 6) {
                            Text(L10n.s(item.rawValue)).font(DroppyUI.emphasisFont(.medium))
                                .lineLimit(1)
                            Text("\(count(item))").font(DroppyUI.emphasisFont(.medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(DroppyUI.Opacity.a80))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: 24)
                        .background(model.storeFilter == item ? DroppyUI.Palette.prominentBlue : .clear, in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.s(item.rawValue))
                    .accessibilityValue(matchCount(count(item)))
                    .accessibilityAddTraits(model.storeFilter == item ? [.isSelected] : [])
                }
            }
            .background(SettingsMetrics.chip.opacity(DroppyUI.Opacity.a75), in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
            .padding(.top, 18)
        }
    }

    /// "1 match" / "51 matches", so a filter chip's count is spoken as a count.
    private func matchCount(_ count: Int) -> String {
        count == 1 ? L10n.s("1 match") : L10n.f("%lld matches", count)
    }

    /// A search that matches nothing says so, with the words to try instead of
    /// an empty page under the chips.
    private var emptyResults: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.systemFont(.s18, weight: .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .accessibilityHidden(true)
            Text(L10n.f("No matches for “%@”", storeQuery))
                .font(DroppyUI.emphasisFont(.semibold))
                .multilineTextAlignment(.center)
            Text(L10n.s("Try another search or filter"))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    /// The trimmed query the results were filtered by.
    private var storeQuery: String {
        model.storeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// Only a row that leaves this list shows a chevron; a row that installs
    /// in place (or cannot be used) must not look like navigation.
    private var navigates: Bool {
        switch item.availability {
        case .page, .pane, .detail: true
        case .toggle, .comingLater, .unavailable: false
        }
    }

    /// What VoiceOver says after the name: what the droplet does, then either
    /// the action the row performs or why there is none.
    private var accessibilityValue: String {
        var parts: [String] = [item.blurb]
        if item.isNew { parts.append(L10n.s("New")) }
        if let reason = notOfferedReason {
            parts.append(reason)
        } else {
            parts.append(actionLabel)
        }
        switch item.author {
        case .droppy: parts.append(L10n.s("By Droppy"))
        case .community: parts.append(L10n.s("Community"))
        }
        return parts.joined(separator: ", ")
    }

    /// The catalog's install count, so "Most installed" sorting is visible.
    /// Rows that cannot be used spend that space on the reason instead.
    @ViewBuilder
    private var installsCount: some View {
        if notOfferedReason == nil {
            HStack(spacing: 3) {
                Image(systemName: "arrow.down.to.line")
                    .font(DroppyUI.systemFont(.s8_5, weight: .semibold))
                Text(DropletCatalog.compact(item.installs))
                    .font(DroppyUI.systemFont(.s10, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(SettingsMetrics.tertiary)
            .frame(minWidth: 30, alignment: .trailing)
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if let reason = notOfferedReason {
            Text(reason)
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 210, alignment: .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        } else {
            HStack(spacing: 4) {
                Image(systemName: isInstalled ? "checkmark.circle.fill" : isDetail ? "info.circle" : "arrow.down.circle.fill")
                    .font(DroppyUI.systemFont(.s11))
                    .foregroundStyle(isInstalled ? DroppyUI.Palette.positiveGreen : DroppyUI.Palette.updateOrange)
                    .accessibilityHidden(true)
                Text(actionLabel)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize()
            }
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
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(item.name)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if item.isNew {
                            Text(L10n.s("New"))
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .padding(.horizontal, DroppyUI.Space.s)
                                .frame(minHeight: DropletStoreLayout.newChipHeight())
                                .background(SettingsMetrics.chip, in: Capsule())
                                .fixedSize()
                                .accessibilityHidden(true)
                        }
                    }
                    Text(item.blurb)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 12)
                installsCount
                authorBadge
                    .accessibilityHidden(true)
                Image(systemName: item.kind.symbol)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                trailingStatus
                if navigates {
                    Image(systemName: "chevron.right")
                        .font(DroppyUI.systemFont(.s8, weight: .bold))
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .opacity(notOfferedReason != nil ? 0.55 : 1)
            .padding(.horizontal, 8)
            .frame(minHeight: 48)
            .background(hovering ? Color.white.opacity(DroppyUI.Opacity.a04) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(notOfferedReason != nil)
        .help(notOfferedReason ?? item.blurb)
        .accessibilityLabel(item.name)
        .accessibilityValue(accessibilityValue)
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

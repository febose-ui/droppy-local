import SwiftUI

struct SettingsRootView: View {
    /// Re-render trigger when the app language changes.
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: DroppyStore
    let version: String
    let onReplayIntro: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var account = LocalAccount.shared
    @State private var storeScrolled = false
    @AppStorage(SettingsKey.shelfEnabled, store: .droppy) private var shelfEnabled = true
    @AppStorage(SettingsKey.basketEnabled, store: .droppy) private var basketEnabled = true
    @AppStorage(SettingsKey.shortcutsFilter, store: .droppy) private var shortcutsFilter = "All"

    private var sidebarSelection: Binding<SettingsRoute?> {
        Binding(
            get: { model.route.sidebarRow },
            set: { if let route = $0 { model.go(route) } }
        )
    }

    var displayPreferences = DroppyDisplayPreferences()

    var body: some View {
        let _ = displayPreferences.apply()
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 209, max: 300)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsMetrics.background.ignoresSafeArea())
                .overlay(alignment: .bottom) {
                    if let toast = model.toast {
                        SToast(text: toast)
                            .padding(.bottom, 22)
                            // The toast floats over the pane; let clicks reach
                            // the controls underneath it.
                            .allowsHitTesting(false)
                            // Reduce Motion keeps the fade, drops the slide.
                            .transition(reduceMotion
                                        ? .opacity
                                        : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .navigationTitle(title)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                            .disabled(!model.canGoBack)
                            .accessibilityLabel(L10n.s("Back"))
                            .help(L10n.s("Back"))
                        Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                            .disabled(!model.canGoForward)
                            .accessibilityLabel(L10n.s("Forward"))
                            .help(L10n.s("Forward"))
                    }
                    if model.route == .store {
                        // Separate items so each gets its own glass capsule.
                        ToolbarItem(placement: .primaryAction) { storeFilter }
                        if #available(macOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                        }
                        ToolbarItem(placement: .primaryAction) { storeSearch }
                    } else {
                        ToolbarItemGroup(placement: .primaryAction) { trailingToolbar }
                    }
                }
        }
        .searchable(text: $model.search, placement: .sidebar, prompt: L10n.s("Search settings"))
        .sheet(item: $model.shortcutSheet) { ShortcutsSheet(group: $0) }
        .environmentObject(model)
        .preferredColorScheme(.dark)
        .id(l10n.revision)
    }

    private var title: String {
        switch model.route {
        case .shortcuts, .audioControl, .converter: ""
        case .store: storeScrolled ? model.route.localizedTitle : ""
        default: model.route.localizedTitle
        }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            // The identity is local to this clone.
            Button { model.go(.account) } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.white.opacity(DroppyUI.Opacity.a28))
                        .frame(width: 44, height: 44)
                        .overlay {
                            Image(systemName: "drop.fill")
                                .font(DroppyUI.systemFont(.s22))
                                .foregroundStyle(.white.opacity(DroppyUI.Opacity.a85))
                        }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(account.profile?.name ?? L10n.s("Droppy Local"))
                            .font(DroppyUI.emphasisFont(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(account.profile?.name ?? L10n.s("Droppy Local"))
                        Text(account.profile == nil ? L10n.s("Create local account") : L10n.s("Local account"))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .selectionDisabled()

            if showsNoSearchMatches {
                Text(L10n.f("No matches for “%@”",
                            model.search.trimmingCharacters(in: .whitespacesAndNewlines)))
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
                    .selectionDisabled()
            }

            // Empty groups disappear while searching, so results never sit
            // under blank section gaps.
            ForEach(filteredSidebarGroups, id: \.index) { group in
                Section {
                    ForEach(group.routes) { row($0) }
                }
            }
            if !filteredDropletRows.isEmpty {
                Section(L10n.s("Droplets")) {
                    ForEach(filteredDropletRows) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var filteredSidebarGroups: [(index: Int, routes: [SettingsRoute])] {
        SettingsRoute.sidebarGroups.enumerated().compactMap { index, routes in
            let matches = routes.filter(model.matches)
            return matches.isEmpty ? nil : (index: index, routes: matches)
        }
    }

    private var filteredDropletRows: [SettingsRoute] {
        SettingsRoute.dropletRows.filter(model.matches)
    }

    private var showsNoSearchMatches: Bool {
        !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && filteredSidebarGroups.isEmpty
            && filteredDropletRows.isEmpty
    }

    private func row(_ route: SettingsRoute) -> some View {
        Label {
            Text(route.localizedTitle)
                .font(DroppyUI.emphasisFont(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(route.localizedTitle)
        } icon: {
            SettingsTile(route: route, size: 20)
        }
        .tag(route)
    }

    private var detail: some View {
        Self.pane(model.route, model: model, store: store, version: version, onReplayIntro: onReplayIntro) { scrolled in
            storeScrolled = scrolled < -90
        }
    }

    /// One place that maps a route to its pane, so a review capture can draw
    /// the same content offscreen without the split view's window chrome.
    @ViewBuilder
    static func pane(_ route: SettingsRoute, model: SettingsModel, store: DroppyStore,
                     version: String, onReplayIntro: @escaping () -> Void,
                     onStoreScroll: @escaping (CGFloat) -> Void = { _ in }) -> some View {
        switch route {
        case .account: LocalAccountPane()
        case .usage: SettingsUsagePane(store: store)
        case .general: GeneralPane(store: store)
        case .store: DropletStorePane(onScroll: onStoreScroll)
        case .shelf: ShelfPane(store: store)
        case .basket: BasketPane()
        case .clipboard: ClipboardPane()
        case .lockScreen: LockScreenPane()
        case .shortcuts: ShortcutsPane()
        case .liveActivities: LiveActivitiesPane()
        case .about: AboutPane(version: version, appIcon: DropletArtwork.appIcon, onReplayIntro: onReplayIntro)
        case .audioControl: AudioControlPane()
        case .converter: ConverterPane()
        case .dropletsParity: ParityDropletsPane()
        case .integrations: IntegrationsPane()
        case .appearance: AppearancePane(store: store)
        case .permissions: PermissionsPane()
        }
    }

    private var storeFilter: some View {
        Menu {
            Picker(L10n.s("Sort"), selection: $model.storeSort) {
                ForEach(DropletSort.allCases) { Text(L10n.s($0.rawValue)).tag($0) }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(L10n.s("Sort droplets"))
        .accessibilityValue(L10n.s(model.storeSort.rawValue))
    }

    private var storeSearch: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.systemFont(.s12))
                .foregroundStyle(SettingsMetrics.secondary)
                .accessibilityHidden(true)
            TextField(L10n.s("Search droplets"), text: $model.storeQuery)
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
                .frame(height: DroppyUI.scaled(15))
                .accessibilityLabel(L10n.s("Search droplets"))
        }
        .padding(.horizontal, 8)
        .frame(width: 310)
    }

    @ViewBuilder
    private var trailingToolbar: some View {
        switch model.route {
        case .shelf: Toggle(L10n.s("Shelf"), isOn: $shelfEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .basket: Toggle(L10n.s("Basket"), isOn: $basketEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .clipboard:
            ClipboardPausedToggle()
                .padding(.horizontal, 6)
        case .lockScreen: EmptyView()
        case .shortcuts:
            Menu {
                ForEach(["All", "Assigned", "Unassigned"], id: \.self) { option in
                    Button(L10n.s(option)) { shortcutsFilter = option }
                }
            } label: {
                Label(L10n.s(shortcutsFilter), systemImage: "line.3.horizontal.decrease").labelStyle(.titleAndIcon)
            }
        case .about:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(DroppyUI.Palette.liveGreen)
                Text(version).font(DroppyUI.systemFont(.s13, weight: .semibold))
            }
            .padding(.horizontal, 8)
        default:
            EmptyView()
        }
    }
}

/// The Clipboard pane's toolbar pause toggle. It observes the shared service
/// itself so a capture does not invalidate the whole Settings window.
private struct ClipboardPausedToggle: View {
    @ObservedObject private var clipboard = ClipboardService.shared

    var body: some View {
        Toggle(L10n.s("Clipboard"), isOn: Binding(
            get: { !clipboard.isPaused },
            set: { clipboard.isPaused = !$0 }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

import SwiftUI

struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: DroppyStore
    let version: String
    let onReplayIntro: () -> Void

    @ObservedObject private var clipboard = ClipboardService.shared
    @State private var storeScrolled = false
    @AppStorage("settings.shelf.enabled") private var shelfEnabled = true
    @AppStorage("settings.basket.enabled") private var basketEnabled = true
    @AppStorage("settings.lock.enabled") private var lockEnabled = true
    @AppStorage("settings.shortcuts.filter") private var shortcutsFilter = "All"

    private var sidebarSelection: Binding<SettingsRoute?> {
        Binding(
            get: { model.route.sidebarRow },
            set: { if let route = $0 { model.go(route) } }
        )
    }

    var body: some View {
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
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .navigationTitle(title)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                            .disabled(!model.canGoBack)
                            .help("Back")
                        Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                            .disabled(!model.canGoForward)
                            .help("Forward")
                    }
                    if model.route == .store {
                        // Separate items so each gets its own glass capsule.
                        ToolbarItem(placement: .primaryAction) { storeFilter }
                        if #available(macOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                        }
                        ToolbarItem(placement: .primaryAction) { storeSearch }
                    } else if model.route == .audioControl || model.route == .converter {
                        if #available(macOS 26.0, *) {
                            ToolbarItem(placement: .primaryAction) { deleteButton }
                                .sharedBackgroundVisibility(.hidden)
                        } else {
                            ToolbarItem(placement: .primaryAction) { deleteButton }
                        }
                    } else {
                        ToolbarItemGroup(placement: .primaryAction) { trailingToolbar }
                    }
                }
        }
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search settings")
        .sheet(item: $model.shortcutSheet) { ShortcutsSheet(group: $0) }
        .environmentObject(model)
        .preferredColorScheme(.dark)
    }

    private var title: String {
        switch model.route {
        case .shortcuts, .audioControl, .converter: ""
        case .store: storeScrolled ? model.route.title : ""
        default: model.route.title
        }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Button { model.notBuilt("Droppy Account") } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 44, height: 44)
                        .overlay {
                            Image(systemName: "person.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Activate Droppy").font(.system(size: 13, weight: .semibold))
                        Text("Droppy Account").font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .selectionDisabled()

            ForEach(SettingsRoute.sidebarGroups.indices, id: \.self) { index in
                Section {
                    ForEach(SettingsRoute.sidebarGroups[index].filter(model.matches)) { row($0) }
                }
            }
            Section("Droplets") {
                ForEach(SettingsRoute.dropletRows.filter(model.matches)) { row($0) }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ route: SettingsRoute) -> some View {
        Label {
            Text(route.title).font(.system(size: 13, weight: .medium))
        } icon: {
            SettingsTile(route: route, size: 20)
        }
        .tag(route)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.route {
        case .general: GeneralPane(store: store)
        case .store: DropletStorePane { storeScrolled = $0 < -90 }
        case .shelf: ShelfPane(store: store)
        case .basket: BasketPane()
        case .clipboard: ClipboardPane()
        case .lockScreen: LockScreenPane()
        case .shortcuts: ShortcutsPane()
        case .liveActivities: LiveActivitiesPane()
        case .about: AboutPane(version: version, appIcon: DropletArtwork.appIcon, onReplayIntro: onReplayIntro)
        case .audioControl: AudioControlPane()
        case .converter: ConverterPane()
        case .appearance: AppearancePane(store: store)
        case .permissions: PermissionsPane()
        }
    }

    /// A solid dark red capsule rather than the toolbar's glass.
    private var deleteButton: some View {
        Button { model.notBuilt("Delete") } label: {
            Text("Delete")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: "#E04A58"))
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Color(hex: "#5A1A22"), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var storeFilter: some View {
        Menu {
            Picker("Sort", selection: $model.storeSort) {
                ForEach(DropletSort.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .menuIndicator(.hidden)
    }

    private var storeSearch: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(SettingsMetrics.secondary)
            TextField("Search droplets", text: $model.storeQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
        }
        .padding(.horizontal, 8)
        .frame(width: 310)
    }

    @ViewBuilder
    private var trailingToolbar: some View {
        switch model.route {
        case .general:
            Button { model.notBuilt("Droppy Sync") } label: {
                Label("Droppy Sync", systemImage: "icloud.fill").labelStyle(.titleAndIcon)
            }
        case .shelf: Toggle("Shelf", isOn: $shelfEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .basket: Toggle("Basket", isOn: $basketEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .clipboard:
            Toggle("Clipboard", isOn: Binding(get: { !clipboard.isPaused }, set: { clipboard.isPaused = !$0 }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .lockScreen: Toggle("Lock screen", isOn: $lockEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.horizontal, 6)
        case .shortcuts:
            Menu {
                ForEach(["All", "Assigned", "Unassigned"], id: \.self) { option in
                    Button(option) { shortcutsFilter = option }
                }
            } label: {
                Label(shortcutsFilter, systemImage: "line.3.horizontal.decrease").labelStyle(.titleAndIcon)
            }
        case .about:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Color(hex: "#30D158"))
                Text(version).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 8)
        default:
            EmptyView()
        }
    }
}

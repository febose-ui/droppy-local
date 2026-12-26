import SwiftUI
import CoreAudio

/// One honest detail sheet per requested droplet. Real work is used where a
/// public API exists; where it does not, the sheet says so plainly instead of
/// showing a switch that pretends to do something.
struct DropletDetailSheet: View {
    let detail: DropletDetail
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SettingsTile(symbol: symbol, colors: colors, size: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.title)
                        .font(DroppyUI.display(15))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(detail.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.s("Droplet Store")).font(DroppyUI.bodyFont(.medium)).foregroundStyle(SettingsMetrics.tertiary)
                }
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(DroppyUI.bodyFont(.bold))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .frame(width: 26, height: 26)
                        .background(SettingsMetrics.chip, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(L10n.s("Close"))
                .accessibilityLabel(L10n.s("Close"))
            }

            Text(detail.summary)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 2)
            }
            .frame(minHeight: 140, maxHeight: 340)
        }
        .padding(18)
        .frame(width: 440)
        .background(SettingsMetrics.background)
    }

    private var symbol: String {
        switch detail {
        case .aiStats: "doc.text.fill"
        case .markets: "chart.line.uptrend.xyaxis"
        case .audioControl: "slider.vertical.3"
        case .thaw: "cube.fill"
        case .dockDoor: "dock.rectangle"
        case .localSend: "dot.radiowaves.left.and.right"
        }
    }

    private var colors: [Color] {
        switch detail {
        case .audioControl: [DroppyUI.Palette.audioOrange, DroppyUI.Palette.audioDeepOrange]
        case .thaw: [DroppyUI.caution, DroppyUI.Palette.thawOrange]
        case .dockDoor: [DroppyUI.Palette.dockDoorIce, DroppyUI.Palette.dockDoorSand]
        default: [DroppyUI.Palette.dropletTile, DroppyUI.Palette.dropletDeepTile]
        }
    }

    @ViewBuilder
    private var content: some View {
        switch detail {
        case .aiStats: AIStatsDetail(onOpenUsage: { dismiss() })
        case .markets: MarketsDetail()
        case .audioControl: AudioControlDetail()
        case .thaw: ThawDetail()
        case .dockDoor: WindowListDetail()
        case .localSend: NearbyShareDetail(onOpenClips: { dismiss() })
        }
    }
}

// MARK: - AI Stats

private struct AIStatsDetail: View {
    let onOpenUsage: () -> Void
    @State private var summary = AgentStatsSummary.empty
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loaded {
                let numbers: [(String, String)] = [
                    (L10n.s("Agent time"), L10n.f("%lld min", Int((summary.agentMinutes.isFinite && summary.agentMinutes > 0 ? min(summary.agentMinutes, Double(Int32.max - 1)) : 0).rounded()))),
                    (L10n.s("Hands on"), summary.handsOnText),
                    (L10n.s("Step-ins"), "\(summary.stepIns)"),
                    (L10n.s("Commits"), "\(summary.commits)"),
                ]
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(numbers, id: \.0) { label, value in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label).font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                            Text(value).font(DroppyUI.font(16, .semibold)).foregroundStyle(Color.white)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.iconTileRadius, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
                if let leverage = summary.leverage {
                    Text(L10n.f("Leverage %.1f×  ·  %lld sessions in the last 7 days", leverage, summary.sessions))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L10n.f("%lld sessions in the last 7 days · hands-on time was not measured", summary.sessions))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(L10n.s("Open all Usage…")) {
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
                    onOpenUsage()
                }
                .buttonStyle(.plain)
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(DroppyUI.info)
            } else {
                // The zeros are not a reading: keep the sheet blank until the
                // recorded activity has actually loaded.
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.s("Reading…"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                .accessibilityElement(children: .combine)
            }
        }
        .task {
            let since = Date().addingTimeInterval(-7 * 86400)
            async let hookedLaps = AgentHub.shared.lapRecorder?.laps(since: since)
            async let loggedLaps = SessionLapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders(), recordsSteps: false)
            async let hostedLaps = T3LapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders(), recordsSteps: false)
            summary = AgentStatsSummary.from(hook: await hookedLaps ?? [], log: await loggedLaps, hosted: await hostedLaps)
            loaded = true
        }
    }
}

// MARK: - Markets

private struct MarketsDetail: View {
    @AppStorage(MarketService.enabledKey, store: .droppy) private var enabled = false
    @ObservedObject private var markets = MarketService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SToggleRow(L10n.s("Market quotes"), key: MarketService.enabledKey, on: false,
                       help: L10n.s("Off by default. Requests only NVDA, GOOGL, BTC and ETH from public endpoints."))
            if enabled {
                if markets.quotes.isEmpty {
                    Text(markets.errorMessage ?? (markets.isFetching ? L10n.s("Loading quotes…") : L10n.s("No quotes yet.")))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(markets.quotes) { quote in
                        HStack {
                            Text(quote.symbol).font(DroppyUI.emphasisFont(.semibold)).frame(width: 48, alignment: .leading)
                            Text(String(format: "$%.2f", quote.price)).font(DroppyUI.emphasisFont()).monospacedDigit()
                            Spacer()
                            if let change = quote.changePercent {
                                Text(String(format: "%+.2f%%", change))
                                    .font(DroppyUI.bodyFont(.medium))
                                    .foregroundStyle(change >= 0 ? DroppyUI.Palette.positiveGreen : DroppyUI.danger)
                            }
                        }
                    }
                    if let error = markets.errorMessage {
                        Text(error).font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button(L10n.s("Refresh")) { Task { await markets.fetch(force: true) } }
                        .buttonStyle(.plain)
                        .foregroundStyle(DroppyUI.info)
                        .disabled(markets.isFetching)
                        .opacity(markets.isFetching ? 0.5 : 1)
                    Spacer()
                    Text(L10n.f("Cached for %llds · no key, no account", Int(MarketService.cacheSeconds)))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                }
            }
        }
        .onChange(of: enabled) { _, _ in
            MarketService.shared.settingsChanged()
        }
        .task {
            if enabled { await markets.fetch() }
        }
    }
}

// MARK: - Audio Control (real system output device; per-app is Coming later)

struct AudioControlDetail: View {
    private struct DeviceRow: Identifiable, Equatable, Sendable {
        let id: AudioDeviceID
        let name: String
        let symbolName: String
    }

    private struct Snapshot: Sendable {
        let devices: [DeviceRow]
        let current: AudioDeviceID?
    }

    @State private var snapshot = Snapshot(devices: [], current: nil)
    @State private var loading = true
    @State private var failedOutput: AudioDeviceID?
    @State private var loader = OffMainValueLoader(load: {
        Snapshot(
            devices: AudioOutput.devices().map {
                DeviceRow(id: $0.id, name: $0.name, symbolName: $0.symbol)
            },
            current: AudioOutput.currentDeviceID()
        )
    })

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.s("System output")).font(DroppyUI.bodyFont(.semibold)).foregroundStyle(SettingsMetrics.secondary)
            if snapshot.devices.isEmpty {
                HStack(spacing: DroppyUI.Space.sm) {
                    if loading { ProgressView().controlSize(.small) }
                    Text(loading ? L10n.s("Reading output devices…") : L10n.s("No output devices found."))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                    if !loading {
                        Button(L10n.s("Refresh")) { Task { await reload() } }
                            .buttonStyle(.plain)
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(DroppyUI.info)
                    }
                }
            } else {
                ForEach(snapshot.devices) { device in
                    HStack(spacing: 8) {
                        Image(systemName: device.symbolName).frame(width: 18)
                            .accessibilityHidden(true)
                        Text(device.name).font(DroppyUI.systemFont(.s12)).lineLimit(1)
                            .truncationMode(.tail)
                            .help(device.name)
                        Spacer()
                        if device.id == snapshot.current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(DroppyUI.Palette.positiveGreen)
                                .accessibilityLabel(L10n.s("In use"))
                        } else {
                            Button(L10n.s("Use")) {
                                let id = device.id
                                Task { await useOutput(id) }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(DroppyUI.info)
                            .accessibilityLabel(L10n.s("Use"))
                            .accessibilityValue(device.name)
                        }
                    }
                    .foregroundStyle(Color.white)
                    .accessibilityElement(children: .contain)
                }
            }
            if failedOutput != nil {
                HStack(spacing: DroppyUI.Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DroppyUI.amber)
                    Text(L10n.s("macOS couldn't switch to that output."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                    Button(L10n.s("Try again")) {
                        if let failedOutput { Task { await useOutput(failedOutput) } }
                    }
                    .buttonStyle(.plain)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.info)
                }
            }
            Text(ComingLater.audioControl.detail)
                .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DroppyUI.Space.xs)
        }
        .overlay {
            if loading && !snapshot.devices.isEmpty { ProgressView().controlSize(.small) }
        }
        .task { await reload() }
    }

    @MainActor
    private func reload() async {
        loading = true
        let ticket = loader.loadFresh()
        if let value = await loader.resolved(ticket) {
            snapshot = value
            loading = false
        }
    }

    @MainActor
    private func useOutput(_ id: AudioDeviceID) async {
        failedOutput = nil
        let changed = await AudioOutput.setDefaultOffMain(id)
        let ticket = loader.loadFresh()
        if let fresh = await loader.resolved(ticket) { snapshot = fresh }
        if !changed { failedOutput = id }
    }
}

// MARK: - Thaw (Droppy's own menu bar icons only)

private struct ThawDetail: View {
    @AppStorage(SettingsKey.menuBarIcon, store: .droppy) private var mainIcon = true
    @AppStorage(SettingsKey.agentsMenuBarItem, store: .droppy) private var agentIcon = false
    @AppStorage(SettingsKey.clipboardMenuBar, store: .droppy) private var clipboardIcon = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SToggleRow(L10n.s("Droppy menu bar icon"), key: SettingsKey.menuBarIcon, on: true, help: L10n.s("Hides Droppy's own menu bar item."))
            SToggleRow(L10n.s("Agent icon"), key: "settings.agents.menuBarItem", on: false, help: L10n.s("Hides Droppy's agent menu bar item."))
            SToggleRow(L10n.s("Clips icon"), key: SettingsKey.clipboardMenuBar, on: false, help: L10n.s("Hides Droppy's clipboard menu bar item."))
            Text(L10n.s("macOS has no public API to hide other apps' menu bar icons. These switches affect only Droppy Local."))
                .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DroppyUI.Space.xs)
        }
    }
}

// MARK: - DockDoor (public window list, no previews)

private struct WindowListDetail: View {
    @State private var windows: [WindowEntry] = []
    @State private var loading = true
    @State private var loader = OffMainValueLoader(load: { WindowList.onScreen() })

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if windows.isEmpty {
                HStack(spacing: DroppyUI.Space.sm) {
                    if loading { ProgressView().controlSize(.small) }
                    Text(loading ? L10n.s("Reading the window list…") : L10n.s("No named windows are on screen right now."))
                        .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                    if !loading {
                        Button(L10n.s("Refresh")) { Task { await reload() } }
                            .buttonStyle(.plain)
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(DroppyUI.info)
                    }
                }
            } else {
                ForEach(windows.prefix(12)) { window in
                    HStack(spacing: 8) {
                        Image(systemName: "app.dashed").frame(width: 18)
                            .accessibilityHidden(true)
                        Text(window.owner).font(DroppyUI.systemFont(.s11, weight: .semibold)).foregroundStyle(Color.white)
                            .lineLimit(1)
                            .help(window.owner)
                        Text(window.title).font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary).lineLimit(1)
                            .truncationMode(.tail)
                            .help(window.title)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(DropletDetail.dockDoor.summary)
                .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DroppyUI.Space.xs)
        }
        .overlay {
            if loading && !windows.isEmpty { ProgressView().controlSize(.small) }
        }
        .task { await reload() }
    }

    @MainActor
    private func reload() async {
        loading = true
        let ticket = loader.loadFresh()
        if let value = await loader.resolved(ticket) {
            windows = value
            loading = false
        }
    }
}

// MARK: - LocalSend (AirDrop from Clips)

private struct NearbyShareDetail: View {
    let onOpenClips: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.s("Select a file clip in Clips and choose Nearby share to send it with AirDrop — no account, no server."))
                .font(DroppyUI.emphasisFont()).foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.s("Open Clips")) {
                NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": "clipboard"])
                onOpenClips()
            }
            .buttonStyle(.plain)
            .foregroundStyle(DroppyUI.info)
            Text(L10n.s("This uses Apple's AirDrop sharing service, not the LocalSend peer protocol. Nothing is sent by this pane itself."))
                .font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

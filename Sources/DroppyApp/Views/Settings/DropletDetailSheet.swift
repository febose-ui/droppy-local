import SwiftUI
import CoreAudio

/// One honest detail sheet per requested droplet. Real work is used where a
/// public API exists; where it does not, the sheet says so plainly instead of
/// showing a switch that pretends to do something.
struct DropletDetailSheet: View {
    let detail: DropletDetail
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.md) {
            HStack(spacing: DroppyUI.Space.md) {
                SettingsTile(symbol: symbol, colors: colors, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.title).font(DroppyUI.font(.title)).foregroundStyle(DroppyUI.text)
                    Text(L10n.s("Droplet Store")).font(DroppyUI.font(.caption, .medium)).foregroundStyle(SettingsMetrics.tertiary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(DroppyUI.font(.caption, .bold))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .frame(width: 24, height: 24)
                        .background(SettingsMetrics.chip, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.s("Close"))
            }

            Text(detail.summary)
                .font(DroppyUI.font(.callout))
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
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
        case .audioControl: [Color(hex: "#FB923C"), Color(hex: "#C2410C")]
        case .thaw: [Color(hex: "#FBBF24"), Color(hex: "#EA8A0B")]
        case .dockDoor: [Color(hex: "#BFE3F5"), Color(hex: "#F5D9A8")]
        default: [Color(hex: "#2B2B2E"), Color(hex: "#111113")]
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
            let numbers: [(String, String)] = [
                (L10n.s("Agent time"), L10n.f("%lld min", Int(summary.agentMinutes.rounded()))),
                (L10n.s("Hands on"), summary.handsOnText),
                (L10n.s("Step-ins"), "\(summary.stepIns)"),
                (L10n.s("Commits"), "\(summary.commits)"),
            ]
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: DroppyUI.Space.sm) {
                ForEach(numbers, id: \.0) { label, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
                        Text(value).font(DroppyUI.font(.title, .semibold)).foregroundStyle(DroppyUI.text)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DroppyUI.Space.md)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: DroppyUI.rXS, style: .continuous))
                }
            }
            if let leverage = summary.leverage {
                Text(L10n.f("Leverage %.1f×  ·  %lld sessions in the last 7 days", leverage, summary.sessions))
                    .font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                Text(L10n.f("%lld sessions in the last 7 days · hands-on time was not measured", summary.sessions))
                    .font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary)
            }
            Button(L10n.s("Open all Usage…")) {
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
                onOpenUsage()
            }
            .buttonStyle(.plain)
            .font(DroppyUI.font(.callout, .medium))
            .foregroundStyle(DroppyUI.linkBlue)
        }
        .task {
            let since = Date().addingTimeInterval(-7 * 86400)
            async let hookedLaps = AgentHub.shared.lapRecorder?.laps(since: since)
            async let loggedLaps = SessionLapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders(), recordsSteps: false)
            async let hostedLaps = T3LapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders(), recordsSteps: false)
            summary = AgentStatsSummary.from(hook: await hookedLaps ?? [], log: await loggedLaps, hosted: await hostedLaps)
            loaded = true
        }
        .overlay {
            if !loaded { ProgressView().controlSize(.small) }
        }
    }
}

// MARK: - Markets

private struct MarketsDetail: View {
    @AppStorage(MarketService.enabledKey, store: .droppy) private var enabled = false
    @ObservedObject private var markets = MarketService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.md) {
            SToggleRow(L10n.s("Market quotes"), key: MarketService.enabledKey, on: false,
                       help: L10n.s("Off by default. Requests only NVDA, GOOGL, BTC and ETH from public endpoints."))
            if enabled {
                if markets.quotes.isEmpty {
                    Text(markets.errorMessage ?? (markets.isFetching ? L10n.s("Loading quotes…") : L10n.s("No quotes yet.")))
                        .font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary)
                } else {
                    ForEach(markets.quotes) { quote in
                        HStack {
                            Text(quote.symbol).font(DroppyUI.font(.callout, .semibold)).frame(width: 48, alignment: .leading)
                            Text(String(format: "$%.2f", quote.price)).font(DroppyUI.font(.callout)).monospacedDigit()
                            Spacer()
                            if let change = quote.changePercent {
                                Text(String(format: "%+.2f%%", change))
                                    .font(DroppyUI.font(.body, .medium))
                                    .foregroundStyle(change >= 0 ? DroppyUI.successBright : DroppyUI.danger)
                            }
                        }
                    }
                    if let error = markets.errorMessage {
                        Text(error).font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
                    }
                }
                HStack {
                    Button(L10n.s("Refresh")) { Task { await markets.fetch(force: true) } }
                        .buttonStyle(.plain)
                        .foregroundStyle(DroppyUI.linkBlue)
                        .disabled(markets.isFetching)
                    Spacer()
                    Text(L10n.f("Cached for %llds · no key, no account", Int(MarketService.cacheSeconds)))
                        .font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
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
    @State private var loader = OffMainValueLoader(load: {
        Snapshot(
            devices: AudioOutput.devices().map {
                DeviceRow(id: $0.id, name: $0.name, symbolName: $0.symbol)
            },
            current: AudioOutput.currentDeviceID()
        )
    })

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.sm) {
            Text(L10n.s("System output")).font(DroppyUI.font(.body, .semibold)).foregroundStyle(SettingsMetrics.secondary)
            if snapshot.devices.isEmpty {
                Text(loading ? L10n.s("Reading output devices…") : L10n.s("No output devices found."))
                    .font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                ForEach(snapshot.devices) { device in
                    HStack(spacing: DroppyUI.Space.sm) {
                        Image(systemName: device.symbolName).frame(width: 18)
                        Text(device.name).font(DroppyUI.font(.callout)).lineLimit(1)
                        Spacer()
                        if device.id == snapshot.current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(DroppyUI.successBright)
                        } else {
                            Button(L10n.s("Use")) {
                                let id = device.id
                                Task { @MainActor in
                                    if let fresh = await loader.performAndReload({ _ = AudioOutput.setDefault(id) }) {
                                        snapshot = fresh
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(DroppyUI.linkBlue)
                        }
                    }
                    .foregroundStyle(DroppyUI.text)
                }
            }
            Text(ComingLater.audioControl.detail)
                .font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DroppyUI.Space.xs)
        }
        .overlay {
            if loading && !snapshot.devices.isEmpty { ProgressView().controlSize(.small) }
        }
        .task {
            let ticket = loader.loadFresh()
            if let value = await loader.resolved(ticket) {
                snapshot = value
                loading = false
            }
        }
    }
}

// MARK: - Thaw (Droppy's own menu bar icons only)

private struct ThawDetail: View {
    @AppStorage(SettingsKey.menuBarIcon, store: .droppy) private var mainIcon = true
    @AppStorage("settings.agents.menuBarItem", store: .droppy) private var agentIcon = false
    @AppStorage(SettingsKey.clipboardMenuBar, store: .droppy) private var clipboardIcon = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SToggleRow(L10n.s("Droppy menu bar icon"), key: SettingsKey.menuBarIcon, on: true, help: L10n.s("Hides Droppy's own menu bar item."))
            SToggleRow(L10n.s("Agent icon"), key: "settings.agents.menuBarItem", on: false, help: L10n.s("Hides Droppy's agent menu bar item."))
            SToggleRow(L10n.s("Clips icon"), key: SettingsKey.clipboardMenuBar, on: false, help: L10n.s("Hides Droppy's clipboard menu bar item."))
            Text(L10n.s("macOS has no public API to hide other apps' menu bar icons. These switches affect only Droppy Local."))
                .font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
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
        VStack(alignment: .leading, spacing: DroppyUI.Space.sm) {
            if windows.isEmpty {
                Text(loading ? L10n.s("Reading the window list…") : L10n.s("No named windows are on screen right now."))
                    .font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                ForEach(windows.prefix(12)) { window in
                    HStack(spacing: DroppyUI.Space.sm) {
                        Image(systemName: "app.dashed").frame(width: 18)
                        Text(window.owner).font(DroppyUI.font(.body, .semibold)).foregroundStyle(DroppyUI.text)
                        Text(window.title).font(DroppyUI.font(.body)).foregroundStyle(SettingsMetrics.secondary).lineLimit(1)
                    }
                }
            }
            Text(DropletDetail.dockDoor.summary)
                .font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DroppyUI.Space.xs)
        }
        .overlay {
            if loading && !windows.isEmpty { ProgressView().controlSize(.small) }
        }
        .task {
            let ticket = loader.loadFresh()
            if let value = await loader.resolved(ticket) {
                windows = value
                loading = false
            }
        }
    }
}

// MARK: - LocalSend (AirDrop from Clips)

private struct NearbyShareDetail: View {
    let onOpenClips: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.md) {
            Text(L10n.s("Select a file clip in Clips and choose Nearby share to send it with AirDrop — no account, no server."))
                .font(DroppyUI.font(.callout)).foregroundStyle(SettingsMetrics.secondary)
            Button(L10n.s("Open Clips")) {
                NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": "clipboard"])
                onOpenClips()
            }
            .buttonStyle(.plain)
            .foregroundStyle(DroppyUI.linkBlue)
            Text(L10n.s("This uses Apple's AirDrop sharing service, not the LocalSend peer protocol. Nothing is sent by this pane itself."))
                .font(DroppyUI.font(.caption)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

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
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.title).font(DroppyUI.display(15)).foregroundStyle(Color.white)
                    Text("Droplet Store").font(.system(size: 10, weight: .medium)).foregroundStyle(SettingsMetrics.tertiary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .frame(width: 24, height: 24)
                        .background(SettingsMetrics.chip, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            Text(detail.summary)
                .font(.system(size: 12))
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
        case .aiStats: AIStatsDetail()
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
    @State private var summary = AgentStatsSummary.empty
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let numbers: [(String, String)] = [
                ("Agent time", "\(Int(summary.agentMinutes.rounded())) min"),
                ("Hands on", summary.handsOnText),
                ("Step-ins", "\(summary.stepIns)"),
                ("Commits", "\(summary.commits)"),
            ]
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(numbers, id: \.0) { label, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                        Text(value).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.white)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            if let leverage = summary.leverage {
                Text("Leverage \(String(format: "%.1f", leverage))×  ·  \(summary.sessions) sessions in the last 7 days")
                    .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                Text("\(summary.sessions) sessions in the last 7 days · hands-on time was not measured")
                    .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            }
        }
        .task {
            let since = Date().addingTimeInterval(-7 * 86400)
            let laps = await AgentHub.shared.lapRecorder?.laps(since: since) ?? []
            summary = AgentStatsSummary.from(laps.map {
                AgentStatsLap(agentSeconds: $0.agentSeconds, handsOnSeconds: $0.handsOnSeconds,
                              stepIns: $0.stepIns, commits: $0.commits.count)
            })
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
        VStack(alignment: .leading, spacing: 10) {
            SToggleRow("Market quotes", key: MarketService.enabledKey, on: false,
                       help: "Off by default. Requests only NVDA, GOOGL, BTC and ETH from public endpoints.")
            if enabled {
                if markets.quotes.isEmpty {
                    Text(markets.errorMessage ?? (markets.isFetching ? "Loading quotes…" : "No quotes yet."))
                        .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                } else {
                    ForEach(markets.quotes) { quote in
                        HStack {
                            Text(quote.symbol).font(.system(size: 12, weight: .semibold)).frame(width: 48, alignment: .leading)
                            Text(String(format: "$%.2f", quote.price)).font(.system(size: 12)).monospacedDigit()
                            Spacer()
                            if let change = quote.changePercent {
                                Text(String(format: "%+.2f%%", change))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(change >= 0 ? Color(hex: "#34C759") : Color(hex: "#FF6B6B"))
                            }
                        }
                    }
                    if let error = markets.errorMessage {
                        Text(error).font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                    }
                }
                HStack {
                    Button("Refresh") { Task { await markets.fetch(force: true) } }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                        .disabled(markets.isFetching)
                    Spacer()
                    Text("Cached for \(Int(MarketService.cacheSeconds))s · no key, no account")
                        .font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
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
        VStack(alignment: .leading, spacing: 8) {
            Text("System output").font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsMetrics.secondary)
            if snapshot.devices.isEmpty {
                Text(loading ? "Reading output devices…" : "No output devices found.")
                    .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                ForEach(snapshot.devices) { device in
                    HStack(spacing: 8) {
                        Image(systemName: device.symbolName).frame(width: 18)
                        Text(device.name).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        if device.id == snapshot.current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: "#34C759"))
                        } else {
                            Button("Use") {
                                let id = device.id
                                Task { @MainActor in
                                    if let fresh = await loader.performAndReload({ _ = AudioOutput.setDefault(id) }) {
                                        snapshot = fresh
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color(hex: "#5B8DF6"))
                        }
                    }
                    .foregroundStyle(Color.white)
                }
            }
            Text(ComingLater.audioControl.detail)
                .font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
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
            SToggleRow("Droppy menu bar icon", key: SettingsKey.menuBarIcon, on: true, help: "Hides Droppy's own menu bar item.")
            SToggleRow("Agent icon", key: "settings.agents.menuBarItem", on: false, help: "Hides Droppy's agent menu bar item.")
            SToggleRow("Clips icon", key: SettingsKey.clipboardMenuBar, on: false, help: "Hides Droppy's clipboard menu bar item.")
            Text("macOS has no public API to hide other apps' menu bar icons. These switches affect only Droppy Local.")
                .font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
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
                Text(loading ? "Reading the window list…" : "No named windows are on screen right now.")
                    .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            } else {
                ForEach(windows.prefix(12)) { window in
                    HStack(spacing: 8) {
                        Image(systemName: "app.dashed").frame(width: 18)
                        Text(window.owner).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white)
                        Text(window.title).font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary).lineLimit(1)
                    }
                }
            }
            Text(DropletDetail.dockDoor.summary)
                .font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Select a file clip in Clips and choose Nearby share to send it with AirDrop — no account, no server.")
                .font(.system(size: 12)).foregroundStyle(SettingsMetrics.secondary)
            Button("Open Clips") {
                NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": "clipboard"])
                onOpenClips()
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(hex: "#5B8DF6"))
            Text("This uses Apple's AirDrop sharing service, not the LocalSend peer protocol. Nothing is sent by this pane itself.")
                .font(.system(size: 10)).foregroundStyle(SettingsMetrics.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

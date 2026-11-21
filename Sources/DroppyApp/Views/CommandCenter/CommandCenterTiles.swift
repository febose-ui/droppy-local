import AppKit
import SwiftUI

/// The shared shell every command-centre tile is drawn in. A tile is a small
/// dark card with a glyph, a title and one fact line; nothing here carries a
/// vendor name, logo or artwork.
struct CommandTileFrame<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = DroppyUI.textSecondary
    var badge: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(DroppyUI.font(11, .semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badge {
                    Text(badge)
                        .font(DroppyUI.font(8, .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: Capsule())
                }
            }
            content
                .font(DroppyUI.font(10))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .notchSurface()
    }
}

/// Live transport state from the app's existing player service. The whole card
/// is the play/pause control, so there is no nested button inside it.
struct PlaybackCommandTile: View {
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        Button {
            player.playPause()
        } label: {
            CommandTileFrame(title: "Now playing", symbol: "music.note", tint: DroppyUI.mint) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.trackName)
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                        Text(player.isPlaying ? (player.source ?? "Playing") : "Paused")
                            .font(DroppyUI.font(9))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(player.isPlaying ? DroppyUI.mint : DroppyUI.text)
                }
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help(player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(player.isPlaying ? "Pause playback" : "Play")
    }
}

/// Stay Awake flips the persisted preference, which is the single path that
/// also drives `AwakeService`'s power assertion. The listed state is the real
/// assertion flag, not a guess.
struct StayAwakeCommandTile: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject private var awake = AwakeService.shared

    var body: some View {
        CommandTileFrame(
            title: "Stay awake",
            symbol: "cup.and.saucer.fill",
            tint: awake.isActive ? DroppyUI.mint : DroppyUI.textSecondary
        ) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(awake.isActive ? "Display held on" : "Mac may sleep")
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(DroppyUI.text)
                    Text(awake.isActive ? "Power assertion active" : "No assertion")
                        .font(DroppyUI.font(9))
                }
                Spacer(minLength: 2)
                Toggle("Stay awake", isOn: $store.stayAwakeEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(store.accentColor)
            }
        }
    }
}

/// Network connection type is public. Bluetooth adapter state is not, so it
/// is labelled honestly instead of being given a dead switch.
struct ConnectivityCommandTile: View {
    @ObservedObject private var stats = SystemStatsService.shared

    private var networkSymbol: String {
        switch stats.networkName.lowercased() {
        case "wi-fi", "wifi": "wifi"
        case "ethernet": "network"
        default: "wifi.slash"
        }
    }

    var body: some View {
        CommandTileFrame(title: "Connectivity", symbol: "wifi", tint: DroppyUI.rest) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: networkSymbol)
                        .font(.system(size: 11, weight: .semibold))
                    Text(stats.networkName.isEmpty ? "Offline" : stats.networkName)
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(DroppyUI.text)
                }
                HStack(spacing: 5) {
                    Image(systemName: "bluetooth")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Bluetooth needs a private API")
                        .font(DroppyUI.font(9))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Spacer(minLength: 2)
                    Button {
                        CallPanelController.shared.show()
                    } label: {
                        Image(systemName: "video")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Open Meetings")
                    .accessibilityLabel("Open Meetings")
                }
            }
        }
    }
}

/// Brightness is read through the app's existing guarded DisplayServices
/// reader. There is no public setter, so the tile is a read-only gauge.
struct BrightnessCommandTile: View {
    private var level: Float? { BrightnessReader.level() }

    var body: some View {
        CommandTileFrame(
            title: "Brightness",
            symbol: "sun.max.fill",
            tint: DroppyUI.amber,
            badge: "read-only"
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(level.map { "\(Int(($0 * 100).rounded()))%" } ?? "Unavailable")
                        .font(DroppyUI.number(15))
                        .foregroundStyle(DroppyUI.text)
                    Spacer(minLength: 2)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(DroppyUI.amber)
                            .frame(width: max(0, geo.size.width * CGFloat(level ?? 0)))
                    }
                }
                .frame(height: 5)
                Text("Adjusting needs a private API · coming later")
                    .font(DroppyUI.font(9))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
        }
    }
}

/// Lists the real system output devices and switches the default through the
/// public Core Audio API. Device enumeration runs off the main thread.
struct OutputCommandTile: View {
    @State private var devices: [AudioOutput.Device] = []
    @State private var current: AudioOutput.Device?
    @State private var loaded = false

    private func reload() {
        Task {
            let snapshot = await AudioOutput.snapshotOffMain()
            onMain {
                self.devices = snapshot.0
                self.current = snapshot.1
                self.loaded = true
            }
        }
    }

    var body: some View {
        Menu {
            if devices.isEmpty {
                Text(loaded ? "No output devices found" : "Reading devices…")
            } else {
                ForEach(devices) { device in
                    Button {
                        if AudioOutput.setDefault(device.id) { reload() }
                    } label: {
                        Label(device.name, systemImage: device.symbol)
                    }
                }
            }
        } label: {
            CommandTileFrame(title: "Sound output", symbol: "hifispeaker.fill", tint: DroppyUI.text) {
                HStack(spacing: 6) {
                    Image(systemName: current?.symbol ?? "speaker.wave.2")
                        .font(.system(size: 12, weight: .semibold))
                    Text(current?.name ?? (loaded ? "No output device" : "Reading devices…"))
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(DroppyPressStyle())
        .onAppear { if !loaded { reload() } }
        .help("Choose the system sound output")
    }
}

/// Shows the newest screenshot the app's monitor has seen and can reveal it in
/// Finder. With no capture yet it reports that it is watching the folder.
struct ScreenshotCommandTile: View {
    @ObservedObject private var monitor = ScreenshotMonitorService.shared

    private var revealURL: URL? { monitor.latestScreenshot?.url }

    var body: some View {
        CommandTileFrame(title: "Screenshots", symbol: "camera.viewfinder", tint: DroppyUI.textSecondary) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(revealURL?.lastPathComponent ?? "Watching your screenshot folder")
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(revealURL == nil ? "New captures appear here" : "Last capture")
                        .font(DroppyUI.font(9))
                }
                Spacer(minLength: 2)
                Button {
                    // Screen Recording is requested only when this opens and
                    // the owner presses Start inside the capture studio.
                    CaptureStudioWindowController.shared.show()
                } label: {
                    Image(systemName: "record.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .buttonStyle(DroppyPressStyle())
                .help("Open Capture Studio")
                .accessibilityLabel("Open Capture Studio")
                if let url = revealURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Reveal in Finder")
                    .accessibilityLabel("Reveal screenshot in Finder")
                }
            }
        }
    }
}

/// Posts a real notification that the lead can wire to Pulse. The tile never
/// claims the launcher is already installed.
struct LauncherCommandTile: View {
    var body: some View {
        Button {
            onMain {
                NotificationCenter.default.post(
                    name: .droppyCommandCenterLaunch,
                    object: nil,
                    userInfo: ["action": "pulse"]
                )
            }
        } label: {
            CommandTileFrame(title: "Pulse", symbol: "bolt.fill", tint: DroppyUI.amber, badge: "request") {
                Text("Quick launcher · open request sent")
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help("Send an open request to Pulse")
        .accessibilityLabel("Open Pulse launcher")
    }
}

/// No timer service exists in this build. The tile states that plainly and
/// deliberately draws no control.
struct TimersCommandTile: View {
    var body: some View {
        CommandTileFrame(
            title: "Timers",
            symbol: "timer",
            tint: DroppyUI.textTertiary,
            badge: "coming later"
        ) {
            Text("No timer service in this build")
                .font(DroppyUI.font(10))
                .foregroundStyle(DroppyUI.textTertiary)
        }
    }
}

/// Maps a tile id to its view.
struct CommandCenterTileView: View {
    let tile: CommandTileID
    @ObservedObject var store: DroppyStore

    var body: some View {
        switch tile {
        case .playback:
            PlaybackCommandTile()
        case .stayAwake:
            StayAwakeCommandTile(store: store)
        case .connectivity:
            ConnectivityCommandTile()
        case .brightness:
            BrightnessCommandTile()
        case .output:
            OutputCommandTile()
        case .screenshot:
            ScreenshotCommandTile()
        case .launcher:
            LauncherCommandTile()
        case .timers:
            TimersCommandTile()
        }
    }
}

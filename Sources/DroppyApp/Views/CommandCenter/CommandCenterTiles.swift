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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(title)
                Spacer(minLength: 2)
                if let badge {
                    Text(badge)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(DroppyUI.card, in: Capsule())
                        .help(badge)
                }
            }
            content
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64 * DroppyUI.typeScale(for: dynamicTypeSize), alignment: .leading)
        .notchSurface()
    }
}

/// Live transport state from the app's existing player service. The whole card
/// is the play/pause control, so there is no nested button inside it.
struct PlaybackCommandTile: View {
    @State private var trackName = NowPlayingService.shared.trackName
    @State private var isPlaying = NowPlayingService.shared.isPlaying
    @State private var source = NowPlayingService.shared.source

    var body: some View {
        Button {
            NowPlayingService.shared.playPause()
        } label: {
            CommandTileFrame(title: L10n.s("Now playing"), symbol: "music.note", tint: DroppyUI.mint) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trackName)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(trackName)
                        Text(isPlaying ? (source ?? L10n.s("Playing")) : L10n.s("Paused"))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                            .help(isPlaying ? (source ?? L10n.s("Playing")) : L10n.s("Paused"))
                    }
                    Spacer(minLength: 2)
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(isPlaying ? DroppyUI.mint : DroppyUI.text)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help(isPlaying ? L10n.s("Pause") : L10n.s("Play"))
        .accessibilityLabel(isPlaying ? L10n.s("Pause playback") : L10n.s("Play"))
        .accessibilityValue("\(trackName) · \(isPlaying ? L10n.s("Playing") : L10n.s("Paused"))")
        .onReceive(NowPlayingService.shared.$trackName.removeDuplicates()) { trackName = $0 }
        .onReceive(NowPlayingService.shared.$isPlaying.removeDuplicates()) { isPlaying = $0 }
        .onReceive(NowPlayingService.shared.$source.removeDuplicates()) { source = $0 }
    }
}

/// Stay Awake flips the persisted preference, which is the single path that
/// also drives `AwakeService`'s power assertion. The listed state is the real
/// assertion flag, not a guess.
struct StayAwakeCommandTile: View {
    @ObservedObject var store: DroppyStore
    @State private var awakeIsActive = AwakeService.shared.isActive

    private var awakePrimaryText: String {
        guard awakeIsActive else { return L10n.s("Mac may sleep") }
        guard let end = store.stayAwakeEndsAt else { return L10n.s("Display held on") }
        return L10n.f("Until %@", end.formatted(date: .omitted, time: .shortened))
    }

    var body: some View {
        CommandTileFrame(
            title: L10n.s("Stay awake"),
            symbol: "cup.and.saucer.fill",
            tint: awakeIsActive ? DroppyUI.mint : DroppyUI.textSecondary
        ) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(awakePrimaryText)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(awakePrimaryText)
                    Text(awakeIsActive ? L10n.s("Power assertion active") : L10n.s("No assertion"))
                        .font(DroppyUI.captionFont())
                        .lineLimit(1)
                        .help(awakeIsActive ? L10n.s("Power assertion active") : L10n.s("No assertion"))
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 3) {
                    Toggle(L10n.s("Stay awake"), isOn: $store.stayAwakeEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(store.accentColor)
                        .help(L10n.s("Keep the display and Mac awake while you work."))
                        .accessibilityHint(L10n.s("Keep the display and Mac awake while you work."))
                    Menu {
                        ForEach(StayAwakeDuration.allCases) { duration in
                            Button(duration.title) { store.stayAwakeDurationMinutes = duration.minutes }
                        }
                    } label: {
                        Text(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                            .font(DroppyUI.captionFont(.medium))
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(L10n.s("Duration"))
                    .accessibilityLabel(L10n.s("Duration"))
                    .accessibilityValue(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                }
            }
        }
        .onReceive(AwakeService.shared.$isActive.removeDuplicates()) { awakeIsActive = $0 }
    }
}

/// Network connection type is public. Bluetooth adapter state is not, so it
/// is labelled honestly instead of being given a dead switch.
struct ConnectivityCommandTile: View {
    @State private var networkName = SystemStatsService.shared.networkName

    private var networkSymbol: String {
        switch networkName.lowercased() {
        case "wi-fi", "wifi": "wifi"
        case "ethernet", "connected": "network"
        default: "wifi.slash"
        }
    }

    private var localizedNetworkName: String {
        switch networkName {
        case "Wi-Fi": L10n.s("Wi-Fi")
        case "Ethernet": L10n.s("Ethernet")
        case "Connected": L10n.s("Connected")
        default: L10n.s("Offline")
        }
    }

    var body: some View {
        CommandTileFrame(title: L10n.s("Connectivity"), symbol: "wifi", tint: DroppyUI.rest) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: networkSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(localizedNetworkName)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .help(localizedNetworkName)
                }
                HStack(spacing: 5) {
                    Image(systemName: "bluetooth")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(L10n.s("Bluetooth needs a private API"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(L10n.s("Bluetooth needs a private API"))
                    Spacer(minLength: 2)
                    Button {
                        CallPanelController.shared.show()
                    } label: {
                        Image(systemName: "video")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.07), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Open Meetings"))
                    .accessibilityLabel(L10n.s("Open Meetings"))
                }
            }
        }
        .onReceive(SystemStatsService.shared.$networkName.removeDuplicates()) { networkName = $0 }
    }
}

/// Brightness is read through the app's existing guarded DisplayServices
/// reader. There is no public setter, so the tile is a read-only gauge.
struct BrightnessCommandTile: View {
    @ObservedObject private var brightness = BrightnessState.shared

    private var level: Float? { brightness.level }

    var body: some View {
        CommandTileFrame(
            title: L10n.s("Brightness"),
            symbol: "sun.max.fill",
            tint: DroppyUI.amber
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(level.map { "\(Int(($0 * 100).rounded()))%" } ?? L10n.s("Unavailable"))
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
                Text(L10n.s("Adjusting needs a private API · coming later"))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(L10n.s("Adjusting needs a private API · coming later"))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s("Brightness"))
            .accessibilityValue(level.map { L10n.f("%lld percent", Int(($0 * 100).rounded())) } ?? L10n.s("Unavailable"))
        }
        .task { brightness.ensureLoaded() }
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

    private var statusText: String {
        if let current {
            return AudioOutput.compactName(name: current.name, transport: current.transport)
        }
        return loaded ? L10n.s("No output device") : L10n.s("Reading devices…")
    }

    var body: some View {
        Menu {
            if devices.isEmpty {
                Text(loaded ? L10n.s("No output devices found") : L10n.s("Reading devices…"))
            } else {
                ForEach(devices) { device in
                    Button {
                        Task {
                            if await AudioOutput.setDefaultOffMain(device.id) { reload() }
                        }
                    } label: {
                        Label(device.name, systemImage: device.symbol)
                    }
                }
            }
        } label: {
            CommandTileFrame(title: L10n.s("Sound output"), symbol: "hifispeaker.fill", tint: DroppyUI.text) {
                HStack(spacing: 6) {
                    Image(systemName: current?.symbol ?? "speaker.wave.2")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(statusText)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(statusText)
                    Spacer(minLength: 2)
                    if !loaded {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .menuIndicator(.hidden)
        .onAppear { if !loaded { reload() } }
        .help(L10n.s("Choose the system sound output"))
        .accessibilityLabel(L10n.s("Sound output"))
        .accessibilityValue(statusText)
        .accessibilityHint(L10n.s("Choose the system sound output"))
    }
}

/// Shows the newest screenshot the app's monitor has seen and can reveal it in
/// Finder. Folder watching is off until the owner explicitly turns it on.
struct ScreenshotCommandTile: View {
    @State private var latestScreenshot = ScreenshotMonitorService.shared.latestScreenshot
    @State private var watchingEnabled = ScreenshotMonitorService.shared.isFolderWatchingEnabled

    private var revealURL: URL? { latestScreenshot?.url }

    static func stateHeadline(watchingEnabled: Bool) -> String {
        watchingEnabled ? L10n.s("On") : L10n.s("Off")
    }

    static var offDetail: String {
        L10n.s("Watch screenshot folder\nmacOS may ask permission")
    }

    private var headline: String {
        if let url = revealURL { return url.lastPathComponent }
        return Self.stateHeadline(watchingEnabled: watchingEnabled)
    }

    private var detail: String {
        if revealURL != nil { return L10n.s("Last capture") }
        return watchingEnabled ? L10n.s("New captures") : Self.offDetail
    }

    var body: some View {
        CommandTileFrame(title: L10n.s("Screenshots"), symbol: "camera.viewfinder", tint: DroppyUI.textSecondary) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(headline)
                    Text(detail)
                        .font(DroppyUI.captionFont())
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Spacer(minLength: 2)
                    if !watchingEnabled {
                        Button {
                            ScreenshotMonitorService.shared.setFolderWatching(true)
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.07), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help(L10n.s("Watch the screenshot folder; macOS may ask permission."))
                        .accessibilityLabel(L10n.s("Watch the screenshot folder; macOS may ask permission."))
                    }
                    Button {
                        // Screen Recording is requested only when this opens and
                        // the owner presses Start inside the capture studio.
                        CaptureStudioWindowController.shared.show()
                    } label: {
                        Image(systemName: "record.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.07), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Open Capture Studio"))
                    .accessibilityLabel(L10n.s("Open Capture Studio"))
                    if let url = revealURL {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.07), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help(L10n.s("Reveal in Finder"))
                        .accessibilityLabel(L10n.s("Reveal screenshot in Finder"))
                    }
                }
            }
        }
        .onReceive(ScreenshotMonitorService.shared.$latestScreenshot) { latestScreenshot = $0 }
        .onReceive(ScreenshotMonitorService.shared.$isFolderWatchingEnabled) { watchingEnabled = $0 }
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
            CommandTileFrame(title: L10n.s("Pulse"), symbol: "bolt.fill", tint: DroppyUI.amber, badge: L10n.s("request")) {
                Text(L10n.s("Quick launcher · open request sent"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(L10n.s("Quick launcher · open request sent"))
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help(L10n.s("Send an open request to Pulse"))
        .accessibilityLabel(L10n.s("Open Pulse launcher"))
        .accessibilityHint(L10n.s("Send an open request to Pulse"))
    }
}

/// The Timer droplet is a real service (registered in `DropletRegistry`) whose
/// countdown already appears on the closed pill. Show that same live countdown
/// here with a start/pause control, rather than claiming no timer exists.
struct TimersCommandTile: View {
    @State private var countdownText = TimerDropletService.shared.countdownText
    @State private var phase = TimerDropletService.shared.phase
    @State private var isRunning = TimerDropletService.shared.isRunning

    var body: some View {
        CommandTileFrame(
            title: L10n.s("Timers"),
            symbol: "timer",
            tint: isRunning ? DroppyUI.mint : DroppyUI.textSecondary
        ) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(countdownText)
                        .font(DroppyUI.number(15).monospacedDigit())
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(phase.label)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(phase.label)
                }
                Spacer(minLength: 2)
                Button {
                    onMain { TimerDropletService.shared.toggle() }
                } label: {
                    Image(systemName: isRunning ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(isRunning ? DroppyUI.mint : DroppyUI.text)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(isRunning ? L10n.s("Pause") : L10n.s("Start"))
                .accessibilityLabel(isRunning ? L10n.s("Pause") : L10n.s("Start"))
                .accessibilityValue("\(countdownText) · \(phase.label)")
            }
        }
        .onReceive(TimerDropletService.shared.$remaining) { remaining in
            let text = TimerDropletLogic.format(remaining)
            if text != countdownText { countdownText = text }
        }
        .onReceive(TimerDropletService.shared.$phase.removeDuplicates()) { phase = $0 }
        .onReceive(TimerDropletService.shared.$isRunning.removeDuplicates()) { isRunning = $0 }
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

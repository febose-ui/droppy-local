import AppKit
import SwiftUI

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
                            .minimumScaleFactor(0.8)
                        Text(isPlaying ? (source ?? L10n.s("Playing")) : L10n.s("Paused"))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(DroppyUI.font(22))
                        .foregroundStyle(isPlaying ? DroppyUI.mint : DroppyUI.text)
                }
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help(isPlaying ? L10n.s("Pause") : L10n.s("Play"))
        .accessibilityLabel(isPlaying ? L10n.s("Pause playback") : L10n.s("Play"))
        .onReceive(NowPlayingService.shared.$trackName.removeDuplicates()) { trackName = $0 }
        .onReceive(NowPlayingService.shared.$isPlaying.removeDuplicates()) { isPlaying = $0 }
        .onReceive(NowPlayingService.shared.$source.removeDuplicates()) { source = $0 }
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
                        .font(DroppyUI.emphasisFont(.semibold))
                    Text(current.map { AudioOutput.compactName(name: $0.name, transport: $0.transport) } ?? (loaded ? L10n.s("No output device") : L10n.s("Reading devices…")))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 2)
                    // At large type the device name needs the chevron's room;
                    // the whole tile is the menu, so the hint can go.
                    if !DroppyUI.isLargeType() {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                }
            }
        }
        .menuIndicator(.hidden)
        .onAppear { if !loaded { reload() } }
        .help(L10n.s("Choose the system sound output"))
    }
}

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
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(awakePrimaryText)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(awakePrimaryText)
                    Text(awakeIsActive ? L10n.s("Power assertion active") : L10n.s("No assertion"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(awakeIsActive ? L10n.s("Power assertion active") : L10n.s("No assertion"))
                }
                HStack(spacing: 6) {
                    Menu {
                        ForEach(StayAwakeDuration.allCases) { duration in
                            Button(duration.title) { store.stayAwakeDurationMinutes = duration.minutes }
                        }
                    } label: {
                        Text(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                            .font(DroppyUI.captionFont(.medium))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(L10n.s("Duration"))
                    .accessibilityLabel(L10n.s("Duration"))
                    .accessibilityValue(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                    Spacer(minLength: 2)
                    Toggle(L10n.s("Stay awake"), isOn: $store.stayAwakeEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(store.accentColor)
                        .help(L10n.s("Keep the display and Mac awake while you work."))
                        .accessibilityHint(L10n.s("Keep the display and Mac awake while you work."))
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
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)
                    Text(L10n.s("Bluetooth needs a private API"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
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


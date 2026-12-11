import AppKit
import SwiftUI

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
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text(awakeIsActive ? L10n.s("Power assertion active") : L10n.s("No assertion"))
                        .font(DroppyUI.captionFont())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 3) {
                    Toggle(L10n.s("Stay awake"), isOn: $store.stayAwakeEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(store.accentColor)
                    Menu {
                        ForEach(StayAwakeDuration.allCases) { duration in
                            Button(duration.title) { store.stayAwakeDurationMinutes = duration.minutes }
                        }
                    } label: {
                        if DroppyUI.isLargeType() {
                            Image(systemName: "timer")
                                .font(DroppyUI.captionFont(.semibold))
                        } else {
                            Text(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                                .font(DroppyUI.captionFont(.medium))
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .accessibilityLabel(L10n.s("Stay awake duration"))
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
        CommandTileFrame(title: L10n.s("Connectivity"), symbol: "wifi", tint: DroppyUI.activity) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: networkSymbol)
                        .font(DroppyUI.bodyFont(.semibold))
                    Text(localizedNetworkName)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                }
                HStack(spacing: 5) {
                    Image(systemName: "bluetooth")
                        .font(DroppyUI.bodyFont(.semibold))
                    Text(L10n.s("Bluetooth needs a private API"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 2)
                    Button {
                        CallPanelController.shared.show()
                    } label: {
                        Image(systemName: "video")
                            .font(DroppyUI.bodyFont(.semibold))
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
            }
        }
        .task { brightness.ensureLoaded() }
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
                    Text(detail)
                        .font(DroppyUI.captionFont())
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Spacer(minLength: 2)
                if !watchingEnabled {
                    Button {
                        ScreenshotMonitorService.shared.setFolderWatching(true)
                    } label: {
                        Image(systemName: "eye")
                            .font(DroppyUI.emphasisFont(.semibold))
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
                        .font(DroppyUI.emphasisFont(.semibold))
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
                            .font(DroppyUI.emphasisFont(.semibold))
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

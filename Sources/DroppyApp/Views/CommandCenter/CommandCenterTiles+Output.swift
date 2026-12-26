import AppKit
import SwiftUI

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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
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


import SwiftUI

// MARK: - Music controls shared by the Music page

struct IslandVolumeSlider: View {
    @ObservedObject var player: NowPlayingService
    var tint: Color

    var body: some View {
        DroppyRulerSlider(
            value: Binding(
                get: { Double(player.volume * 100.0) },
                set: { player.setVolume($0 / 100.0) }
            ),
            range: 0...100,
            step: 1,
            majorStep: 10,
            tintColor: tint,
            showsReadout: true
        )
    }
}

/// Permission recovery is explicit; opening this row never requests access.
struct MediaRecoveryRow: View {
    @ObservedObject var player: NowPlayingService
    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(player.errorMessage ?? "")
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.amber)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if player.scriptFailure == .automationDenied {
                    Button(L10n.s("Automation Settings…")) { NSWorkspace.shared.open(Self.automationSettingsURL) }
                }
                Button(L10n.s("Try Again")) { player.refresh() }
            }
            .font(DroppyUI.captionFont(.semibold))
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

import SwiftUI
import ImageIO
import UniformTypeIdentifiers

extension IslandClipboardView {
    // MARK: Header

    var headerControls: some View {
        HStack(spacing: 6) {
            if let onBack {
                headerButton("chevron.left", tint: Color.primary.opacity(0.8), help: L10n.s("Back")) { onBack() }
            }
            headerButton("plus", tint: Self.tint, help: L10n.s("Add files to Clips"), action: chooseFiles)
            headerButton(
                clipboard.isPaused ? "play.fill" : "pause.fill",
                tint: clipboard.isPaused ? DroppyUI.amber : Color.secondary,
                help: clipboard.isPaused ? L10n.s("Resume clipboard history") : L10n.s("Pause clipboard tracking")
            ) {
                clipboard.isPaused.toggle()
            }
            if clipboard.canUndoClear {
                headerButton("arrow.uturn.backward", tint: DroppyUI.mint, help: L10n.s("Undo clear")) {
                    clipboard.undoClear()
                    LiveActivityCenter.shared.announce(L10n.s("Clipboard clear undone"), symbol: "arrow.uturn.backward", tint: DroppyUI.successHex)
                }
            }
            headerButton("trash", tint: Color.secondary, help: L10n.s("Clear history (pinned clips stay)")) {
                clipboard.clearAll()
                if clipboard.canUndoClear {
                    LiveActivityCenter.shared.announce(L10n.s("Clipboard cleared · undo available"), symbol: "arrow.uturn.backward", tint: DroppyUI.amberHex)
                }
            }
        }
    }

    func headerButton(
        _ symbol: String, tint: Color, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(help)
        .help(help)
    }

}

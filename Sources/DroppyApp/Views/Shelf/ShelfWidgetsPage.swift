import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Every part of the island as an app icon: the shelf's and the school pages.
struct ShelfWidgetsPage: View {
    let showsTray: Bool
    let onTray: () -> Void
    let onNowPlaying: () -> Void
    let onClipboard: () -> Void
    let onAudioControl: () -> Void
    var onOpen: ((NotchHUDView.Tab) -> Void)?

    private let columns = Array(repeating: GridItem(.fixed(72), spacing: 6), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            if showsTray {
                tile("File Tray", symbol: "folder.fill", colors: ["#6BC5FF", "#1B7BE8"], action: onTray)
            }
            tile("Now Playing", symbol: "waveform", colors: ["#C81E2E", "#7F0D18"], action: onNowPlaying)
            tile("Clipboard", symbol: "doc.plaintext.fill", colors: ["#262626", "#141414"], glyph: Color(hex: "#38BDF8"), action: onClipboard)
            tile("Audio Control", symbol: "slider.vertical.3", colors: ["#E9731B", "#A63C07"], action: onAudioControl)
            if let onOpen {
                tile("Schedule", symbol: NotchHUDView.Tab.today.icon, colors: ["#FBBF24", "#D97706"]) { onOpen(.today) }
                tile("Homework", symbol: NotchHUDView.Tab.homework.icon, colors: ["#34D399", "#0F766E"]) { onOpen(.homework) }
                tile("Focus", symbol: NotchHUDView.Tab.focus.icon, colors: ["#F472B6", "#BE185D"]) { onOpen(.focus) }
                tile("Notes", symbol: NotchHUDView.Tab.notes.icon, colors: ["#FACC15", "#A16207"]) { onOpen(.notes) }
                tile("Stats", symbol: NotchHUDView.Tab.stats.icon, colors: ["#A78BFA", "#6D28D9"]) { onOpen(.stats) }
                tile("Agents", symbol: NotchHUDView.Tab.agents.icon, colors: ["#22D3EE", "#0E7490"]) { onOpen(.agents) }
            }
        }
        .padding(.top, 42)
        .frame(width: ShelfPage.widgets.size.width, height: ShelfPage.widgets.size.height, alignment: .top)
    }

    private func tile(_ title: String, symbol: String, colors: [String], glyph: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom))
                    .frame(width: 54, height: 54)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(glyph)
                    }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize()
            }
            .frame(width: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

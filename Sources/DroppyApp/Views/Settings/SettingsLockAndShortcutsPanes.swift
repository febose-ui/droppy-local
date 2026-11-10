import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    var body: some View {
        SPinnedPage(caption: "Now Playing") {
            Color(hex: "#1414E8")
                .frame(width: SettingsMetrics.contentWidth, height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(14)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } content: {
            VStack(spacing: 10) {
                SCard {
                    SToggleRow("High Alert", key: "lock.highAlert", on: true)
                    SToggleRow("Fullscreen animated artwork", key: "lock.artwork", on: true)
                }
                SCard { SLinkRow(title: "Now Playing", subtitle: "The media card on the lock screen and its position.") }
            }
            .padding(.bottom, 29)
            SSection(title: "Edge sliders") {
                SCard {
                    SToggleRow("Volume slider", key: "lock.volume", on: true, help: "Slide along the edge to change volume.", symbol: "speaker.wave.2.fill")
                    SToggleRow("Brightness slider", key: "lock.brightness", on: true, help: "Slide along the edge to change brightness.", symbol: "sun.max.fill")
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Keep visible during screensaver", key: "lock.screensaver", help: "Stay on screen while the screensaver runs.")
                    SSliderRow("Keep screen awake", key: "lock.awake", range: 0...60, initial: 0, snap: 5) { value in
                        value == 0 ? "Off" : "\(Int(value))m"
                    }
                }
            }
            SSection(title: "Widget backgrounds") {
                SCard {
                    SToggleRow("Darker timer background", key: "lock.darkTimer", symbol: "circle.lefthalf.filled")
                    SToggleRow("Darker high alert background", key: "lock.darkAlert", symbol: "circle.lefthalf.filled")
                }
            }
            SSection(title: "Small widgets", trailingSpace: 0) {
                SCard { SToggleRow("Status widgets row", key: "lock.statusRow", help: "Battery and connection icons in one row.", symbol: "square.grid.2x2.fill") }
            }
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SHero(route: .shortcuts, subtitle: "All of Droppy’s key combinations, together.")
            SSection(title: "Hyper key", trailingSpace: 0) {
                VStack(spacing: 10) {
                    SCard { SToggleRow("Hyper key", key: "shortcuts.hyper", help: "Treat Caps Lock as ⌃⌥⇧⌘.") }
                    SCard { SLinkRow(title: "Shelf", subtitle: "Open the shelf at a chosen widget.", iconRoute: .shelf) { model.shortcutSheet = .shelf } }
                    SCard { SLinkRow(title: "Basket", subtitle: "Call the basket mid-drag and move between baskets.", iconRoute: .basket) { model.shortcutSheet = .basket } }
                    SCard { SLinkRow(title: "Clipboard", subtitle: "Open your history and act on what’s selected.", iconRoute: .clipboard) { model.shortcutSheet = .clipboard } }
                    SCard { SLinkRow(title: "Live Activities", subtitle: "Change the keyboard backlight from anywhere.", iconRoute: .liveActivities) }
                }
            }
        }
    }
}

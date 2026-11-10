import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf

struct ShelfPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection {
                SCard {
                    SMenuRow(title: "Shelf size", help: "How large the open shelf is.", key: "shelf.size", options: ["Compact", "Regular", "Large"], selected: "Regular", symbols: ["Compact": "rectangle.compress.vertical", "Regular": "tray", "Large": "rectangle.expand.vertical"])
                }
            }
            SSection(title: "Widgets") {
                SCard {
                    SBlockRow(title: "Custom Shelf", help: "Press and hold a widget to rearrange it.") {
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 211, seed: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                VStack(spacing: 0) {
                                    MockPlayer(scale: 1)
                                        .padding(.horizontal, 18)
                                        .padding(.top, 20)
                                        .padding(.bottom, 16)
                                        .frame(width: 330)
                                        .frame(height: 168)
                                        .background(NotchMock(bottomRadius: 32).fill(.black))
                                        .padding(.top, 22)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity)
                                TapBadge()
                            }
                        }
                    }
                    SBlockRow(title: "Widget icons", help: "Show widgets as a grid of icons.") {
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 164, seed: 9) {
                            ZStack(alignment: .bottomTrailing) {
                                VStack(spacing: 0) {
                                    HStack(spacing: 22) {
                                        widget("File Tray", symbol: "folder.fill", colors: [Color(hex: "#6BC5FF"), Color(hex: "#1B7BE8")])
                                        widget("Now Playing", symbol: "waveform", colors: [Color(hex: "#E11D2E"), Color(hex: "#8F0B18")])
                                        widget("Clipboard", symbol: "doc.plaintext.fill", colors: [Color(hex: "#262626"), Color(hex: "#141414")], glyph: Color(hex: "#38BDF8"))
                                        widget("Audio Control", symbol: "slider.vertical.3", colors: [Color(hex: "#FB923C"), Color(hex: "#C2410C")])
                                    }
                                    .frame(width: 356, height: 118)
                                    .background(NotchMock(bottomRadius: 28).fill(.black))
                                    .padding(.top, 22)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity)
                                TapBadge()
                            }
                        }
                    }
                    SBlockRow(title: "Favorites", help: "Pin the widgets you use most.") {
                        HStack {
                            Spacer()
                            CloudBanner(width: 226, height: 80, seed: 10) { FavoritesMock() }
                            Spacer()
                        }
                        .padding(.bottom, 6)
                    }
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Auto-collapse", key: SettingsKey.autoCollapse, on: true, help: "Close the shelf when the pointer leaves it.")
                    SSliderRow("Collapse delay", key: SettingsKey.collapseDelay, range: 0.1...2, initial: NotchPanel.defaultCollapseDelay, help: "How long to wait before closing.") { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    SRow(title: "Auto-expand", help: "Open the shelf when the pointer rests on the notch.") { SSwitch(isOn: $store.hoverToExpand) }
                    SSpeedRow("Animation speed", key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                    SToggleRow("Gestures", key: "shelf.gestures", on: true, help: "Swipe between widgets.")
                    SToggleRow("Show navigation", key: "shelf.navigation", on: true, help: "Show the page control under the shelf.")
                }
            }
            SSection(title: "File tray") {
                SCard {
                    SToggleRow("Show file tray", key: "shelf.fileTray", on: true, help: "Keep a place for dropped files.")
                    SToggleRow("Open tray after drop", key: "shelf.openAfterDrop", on: true, help: "Jump to the tray when files land.")
                    SMenuRow(title: "File retention", help: "How long files stay in the tray.", key: "shelf.retention", options: ["1 hour", "1 day", "1 week", "Forever"], selected: "1 day")
                    SToggleRow("Sync with basket", key: SettingsKey.basketSyncShelf, help: "Share files with the Basket.")
                }
            }
            SSection(title: "Keyboard shortcuts", trailingSpace: 0) {
                SCard { SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
    }

    private func widget(_ title: String, symbol: String, colors: [Color], glyph: Color = .white) -> some View {
        VStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .frame(width: 44, height: 44)
                .overlay { Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(glyph) }
            Text(title).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: 66)
    }
}

struct TapBadge: View {
    var body: some View {
        Image(systemName: "hand.tap.fill")
            .font(.system(size: 11))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(.black.opacity(0.6), in: Circle())
            .padding(10)
    }
}

struct FavoritesMock: View {
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "house.fill").foregroundStyle(.white)
            Image(systemName: "tray.fill").foregroundStyle(.white.opacity(0.55))
            Image(systemName: "square.grid.2x2.fill").foregroundStyle(.white.opacity(0.55))
            Image(systemName: "plus").foregroundStyle(.white.opacity(0.55))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(.white.opacity(0.14), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1) }
    }
}

// MARK: - Basket

struct BasketPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            VStack(spacing: 10) {
                SCard {
                    SToggleRow("Instant appear", key: "basket.instant", help: "Show the basket the moment a drag starts.")
                    SSliderRow("Shake sensitivity", key: "basket.shake", range: 0...4, initial: 2, step: 1, help: "How firmly to shake a drag to call the basket.", trackWidth: 287) { value in
                        ["Gentle", "Soft", "Balanced", "Firm", "Strong"][Int(value)]
                    }
                    SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .basket }
                    SToggleRow("Auto-hide", key: "basket.autoHide", help: "Tuck the basket away when it is idle.")
                }
                SCard { SToggleRow("Sync with shelf", key: "basket.syncShelf", help: "Share files with the shelf’s tray.") }
                SCard {
                    SToggleRow("Multi-Basket", key: "basket.multi", on: true, help: "Keep several baskets at once.")
                    SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .multiBasket }
                }
            }
        }
    }
}

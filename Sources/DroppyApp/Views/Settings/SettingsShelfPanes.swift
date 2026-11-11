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
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Auto-collapse", key: SettingsKey.autoCollapse, on: true, help: "Close the shelf when the pointer leaves it.")
                    SSliderRow("Collapse delay", key: SettingsKey.collapseDelay, range: 0.1...2, initial: NotchPanel.defaultCollapseDelay, help: "How long to wait before closing.") { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    SRow(title: "Auto-expand", help: "Open the shelf when the pointer rests on the notch.") { SSwitch(isOn: $store.hoverToExpand) }
                    SSpeedRow("Animation speed", key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                    SToggleRow("Show navigation", key: "shelf.navigation", on: true, help: "Show the page control under the shelf.")
                }
            }
            SSection(title: "Keyboard shortcuts", trailingSpace: 0) {
                SCard { SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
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
                SCard {
                    SToggleRow("Multi-Basket", key: "basket.multi", on: true, help: "Keep several baskets at once.")
                    SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .multiBasket }
                }
            }
        }
    }
}

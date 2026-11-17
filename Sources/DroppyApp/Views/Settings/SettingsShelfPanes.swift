import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf

struct ShelfPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection(title: "Size") {
                SCard {
                    SMenuRow(title: "Shelf size", help: "How large the open shelf is.", key: "shelf.size", options: ["Compact", "Regular", "Large"], selected: "Regular", symbols: ["Compact": "rectangle.compress.vertical", "Regular": "tray", "Large": "rectangle.expand.vertical"])
                }
            }
            SSection(title: "Opening and closing") {
                SCard {
                    SRow(title: "Auto-expand", help: "Open the shelf when the pointer rests on the notch.") { SSwitch(isOn: $store.hoverToExpand) }
                    SToggleRow("Auto-collapse", key: SettingsKey.autoCollapse, on: true, help: "Close the shelf when the pointer leaves it.")
                    SSliderRow("Collapse delay", key: SettingsKey.collapseDelay, range: 0.1...2, initial: NotchPanel.defaultCollapseDelay, help: "How long to wait before closing.") { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    SSpeedRow("Animation speed", key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                }
            }
            SSection(title: "Pages") {
                SCard {
                    SToggleRow("Show page dots", key: "shelf.navigation", on: true, help: "Show the dots under the shelf that switch between pages.")
                }
            }
            SSection(title: "Shortcuts", trailingSpace: 0) {
                SCard { SButtonRow(title: "Shelf shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
    }

}

// MARK: - Basket

struct BasketPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection(title: "Calling the basket") {
                SCard {
                    SToggleRow("Instant appear", key: "basket.instant", help: "Show the basket the moment a drag starts.")
                    SSliderRow("Shake sensitivity", key: "basket.shake", range: 0...4, initial: 2, step: 1, help: "How firmly to shake a drag to call the basket.", trackWidth: 287) { value in
                        ["Gentle", "Soft", "Balanced", "Firm", "Strong"][Int(value)]
                    }
                }
            }
            SSection(title: "Keeping baskets") {
                SCard {
                    SToggleRow("Auto-hide", key: "basket.autoHide", help: "Tuck the basket away when it is idle.")
                    SToggleRow("Multi-Basket", key: "basket.multi", on: true, help: "Keep several baskets at once.")
                }
            }
            SSection(title: "Shortcuts", trailingSpace: 0) {
                SCard {
                    SButtonRow(title: "Basket shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .basket }
                    SButtonRow(title: "Multi-Basket shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .multiBasket }
                }
            }
        }
    }
}

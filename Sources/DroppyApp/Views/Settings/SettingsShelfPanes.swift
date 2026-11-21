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
            SSection(title: "Files") {
                SCard {
                    // "1 day" is ShelfTrayStore's effective default when no value
                    // is stored; the other three are the explicit retention cases.
                    // Stored strings are unchanged so old preferences still apply.
                    SMenuRow(title: "File retention", help: "How long files stay in the tray. Pinned files and kept folders stay until you remove them.",
                             key: ShelfTrayStore.retentionKey, options: ["1 hour", "1 day", "1 week", "Forever"], selected: "1 day")
                    SToggleRow("Sync floating tray", key: ShelfTrayStore.traySyncKey,
                               help: "Share saved file paths, pins and folder groups with the floating tray. Live drags are not mirrored.")
                    SToggleRow("Tracked files go to tray", key: TrackedFolders.trayDestinationKey,
                               help: "New settled files from tracked folders also land in the file tray, in addition to Clips.")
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
                        ShakeDetector.sensitivityLabel(for: Int(value))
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

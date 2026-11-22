import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf

struct ShelfPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection(title: L10n.s("Size")) {
                SCard {
                    SMenuRow(title: L10n.s("Shelf size"), help: L10n.s("How large the open shelf is."), key: "shelf.size", options: ["Compact", "Regular", "Large"], selected: "Regular", symbols: ["Compact": "rectangle.compress.vertical", "Regular": "tray", "Large": "rectangle.expand.vertical"])
                }
            }
            SSection(title: L10n.s("Opening and closing")) {
                SCard {
                    SRow(title: L10n.s("Auto-expand"), help: L10n.s("Open the shelf when the pointer rests on the notch.")) { SSwitch(isOn: $store.hoverToExpand) }
                    SToggleRow(L10n.s("Auto-collapse"), key: SettingsKey.autoCollapse, on: true, help: L10n.s("Close the shelf when the pointer leaves it."))
                    SSliderRow(L10n.s("Collapse delay"), key: SettingsKey.collapseDelay, range: 0.1...2, initial: NotchPanel.defaultCollapseDelay, help: L10n.s("How long to wait before closing.")) { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    SSpeedRow(L10n.s("Animation speed"), key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                }
            }
            SSection(title: L10n.s("Pages")) {
                SCard {
                    SToggleRow(L10n.s("Show page dots"), key: "shelf.navigation", on: true, help: L10n.s("Show the dots under the shelf that switch between pages."))
                }
            }
            SSection(title: L10n.s("Files")) {
                SCard {
                    // "1 day" is ShelfTrayStore's effective default when no value
                    // is stored; the other three are the explicit retention cases.
                    // Stored strings are unchanged so old preferences still apply.
                    SMenuRow(title: L10n.s("File retention"), help: L10n.s("How long files stay in the Basket. Pinned files and kept folders stay until you remove them."),
                             key: ShelfTrayStore.retentionKey, options: ["1 hour", "1 day", "1 week", "Forever"], selected: "1 day")
                    SToggleRow(L10n.s("Sync floating tray"), key: ShelfTrayStore.traySyncKey,
                               help: L10n.s("Share saved file paths, pins and folder groups with the floating tray. Live drags are not mirrored."))
                    SToggleRow(L10n.s("Tracked files go to the Basket"), key: TrackedFolders.trayDestinationKey,
                               help: L10n.s("New settled files from tracked folders also park in the Basket, in addition to Clips."))
                }
            }
            SSection(title: L10n.s("Shortcuts"), trailingSpace: 0) {
                SCard { SButtonRow(title: L10n.s("Shelf shortcuts"), help: shortcutsHelp, button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
    }

}

// MARK: - Basket

struct BasketPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection(title: L10n.s("Calling the basket")) {
                SCard {
                    SToggleRow(L10n.s("Instant appear"), key: "basket.instant", help: L10n.s("Show the basket the moment a drag starts."))
                    SSliderRow(L10n.s("Shake sensitivity"), key: "basket.shake", range: 0...4, initial: 2, step: 1, help: L10n.s("How firmly to shake a drag to call the basket."), trackWidth: 287) { value in
                        ShakeDetector.sensitivityLabel(for: Int(value))
                    }
                }
            }
            SSection(title: L10n.s("Keeping baskets")) {
                SCard {
                    SToggleRow(L10n.s("Auto-hide"), key: "basket.autoHide", help: L10n.s("Tuck the basket away when it is idle."))
                    SToggleRow(L10n.s("Multi-Basket"), key: "basket.multi", on: true, help: L10n.s("Keep several baskets at once."))
                }
            }
            SSection(title: L10n.s("Shortcuts"), trailingSpace: 0) {
                SCard {
                    SButtonRow(title: L10n.s("Basket shortcuts"), help: shortcutsHelp, button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .basket }
                    SButtonRow(title: L10n.s("Multi-Basket shortcuts"), help: shortcutsHelp, button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .multiBasket }
                }
            }
        }
    }
}

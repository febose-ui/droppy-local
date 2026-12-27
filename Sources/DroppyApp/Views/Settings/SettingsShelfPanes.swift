import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf

struct ShelfPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.shelfEnabled, store: .droppy) private var shelfEnabled = true
    @AppStorage(SettingsKey.autoCollapse, store: .droppy) private var autoCollapse = true

    /// The one sentence every off switch uses. It names the state instead of
    /// leaving greyed rows to look broken.
    private var offNote: String { L10n.s("Stays off until you turn it on.") }

    var body: some View {
        SPage {
            SSection(title: L10n.s("Shelf"), subtitle: shelfEnabled ? nil : offNote) {
                SCard {
                    SToggleRow(L10n.s("Shelf"), key: SettingsKey.shelfEnabled, on: true)
                }
            }
            SSection(title: L10n.s("Size"), subtitle: shelfEnabled ? nil : offNote) {
                SCard {
                    // The size scales the Music page only; with the shelf off
                    // it has nothing to draw, so the row is disabled rather
                    // than changing a value the notch never reads.
                    ShelfMenuRow(
                        L10n.s("Shelf size"),
                        help: L10n.s("How large the open shelf is."),
                        key: "shelf.size",
                        options: ["Compact", "Regular", "Large"],
                        selected: "Regular",
                        symbols: [
                            "Compact": "rectangle.compress.vertical",
                            "Regular": "tray",
                            "Large": "rectangle.expand.vertical",
                        ]
                    )
                }
                .disabled(!shelfEnabled)
            }
            SSection(title: L10n.s("Opening and closing")) {
                SCard {
                    SRow(title: L10n.s("Auto-expand"), help: L10n.s("Open the shelf when the pointer rests on the notch.")) {
                        SSwitch(isOn: $store.hoverToExpand, label: L10n.s("Auto-expand"))
                            .accessibilityLabel(L10n.s("Auto-expand"))
                    }
                    SToggleRow(L10n.s("Auto-collapse"), key: SettingsKey.autoCollapse, on: true, help: L10n.s("Close the shelf when the pointer leaves it."))
                    SSliderRow(L10n.s("Collapse delay"), key: SettingsKey.collapseDelay, range: 0.1...2, initial: NotchPanel.defaultCollapseDelay, help: L10n.s("How long to wait before closing.")) { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    // The delay belongs to Auto-collapse; with it off the
                    // slider would store a number nothing reads.
                    .disabled(!autoCollapse)
                    SSpeedRow(L10n.s("Animation speed"), key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                }
            }
            SSection(title: L10n.s("Pages")) {
                SCard {
                    ShelfMenuRow(
                        L10n.s("Opening page"),
                        help: L10n.s("Which page the notch opens onto by default."),
                        key: SettingsKey.openingTab,
                        options: ["Schedule", "Music", "Usage", "Homework", "Notes", "Files", "Clips", "Agents"],
                        selected: "Schedule",
                        symbols: [
                            "Schedule": "calendar",
                            "Music": "music.note",
                            "Usage": "chart.bar.xaxis",
                            "Homework": "checklist",
                            "Notes": "note.text",
                            "Files": "folder.fill",
                            "Clips": "doc.on.clipboard.fill",
                            "Agents": "sparkles",
                        ]
                    )
                    SToggleRow(L10n.s("Show page dots"), key: "shelf.navigation", on: true, help: L10n.s("Show the dots under the shelf that switch between pages."))
                }
            }
            SSection(title: L10n.s("Files")) {
                SCard {
                    // Retention deletes rows from every basket once their time
                    // is up, so the consequence is a visible subtitle, not a
                    // tooltip. "1 day" is ShelfTrayStore's effective default;
                    // stored strings are unchanged.
                    ShelfMenuRow(L10n.s("File retention"),
                                 subtitle: L10n.s("How long files stay in the Basket. Pinned files and kept folders stay until you remove them."),
                                 key: ShelfTrayStore.retentionKey,
                                 options: ["1 hour", "1 day", "1 week", "Forever"],
                                 selected: "1 day")
                    SToggleRow(L10n.s("Protect originals"), key: SettingsKey.protectOriginals,
                               help: L10n.s("Keep a private copy in a basket, so moving or changing the original does not affect it."))
                    SToggleRow(L10n.s("Tracked files go to the Basket"), key: TrackedFolders.trayDestinationKey,
                               help: L10n.s("New settled files from tracked folders also park in the Basket, in addition to Clips."))
                }
            }
            SSection(title: L10n.s("Shortcuts"), subtitle: shortcutsHelp, trailingSpace: 0) {
                SCard { SButtonRow(title: L10n.s("Shelf shortcuts"), button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
    }
}

/// `SMenuRow` with the row name and current choice exposed to VoiceOver. The
/// shared menu draws the selected title but leaves its purpose to the adjacent
/// label, which a rotor user cannot hear while the menu owns focus.
private struct ShelfMenuRow: View {
    let title: String
    var subtitle: String?
    var help: String?
    let key: String
    let options: [String]
    let selected: String
    var symbols: [String: String] = [:]
    @AppStorage private var selection: String

    init(_ title: String, subtitle: String? = nil, help: String? = nil, key: String,
         options: [String], selected: String, symbols: [String: String] = [:]) {
        self.title = title
        self.subtitle = subtitle
        self.help = help
        self.key = key
        self.options = options
        self.selected = selected
        self.symbols = symbols
        _selection = AppStorage(wrappedValue: selected, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        SRow(title: title, subtitle: subtitle, help: help) {
            SMenu(key: key, options: options, selected: selected, symbols: symbols)
                .accessibilityLabel(title)
                .accessibilityValue(L10n.s(selection))
        }
    }
}

// MARK: - Basket

struct BasketPane: View {
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.basketEnabled, store: .droppy) private var basketEnabled = true

    /// The one sentence every off switch uses. It names the state instead of
    /// leaving greyed rows to look broken.
    private var offNote: String { L10n.s("Stays off until you turn it on.") }

    var body: some View {
        SPage {
            SSection(title: L10n.s("Basket"), subtitle: basketEnabled ? nil : offNote) {
                SCard {
                    SToggleRow(L10n.s("Basket"), key: SettingsKey.basketEnabled, on: true,
                               help: L10n.s("Shake while dragging files to call a small basket that follows your workflow."))
                }
            }
            SSection(title: L10n.s("Calling the basket"), subtitle: basketEnabled ? nil : offNote) {
                SCard {
                    SToggleRow(L10n.s("Instant appear"), key: SettingsKey.basketInstant, help: L10n.s("Show the basket the moment a drag starts."))
                    // One slider width for every settings pane, so the chip
                    // lines up with the other rows instead of drifting left.
                    SSliderRow(L10n.s("Shake sensitivity"), key: SettingsKey.basketShake, range: 0...4, initial: 2, step: 1, help: L10n.s("How firmly to shake a drag to call the basket.")) { value in
                        ShakeDetector.sensitivityLabel(for: Int(value))
                    }
                }
                .disabled(!basketEnabled)
            }
            SSection(title: L10n.s("Keeping baskets"), subtitle: basketEnabled ? nil : offNote) {
                SCard {
                    SToggleRow(L10n.s("Auto-hide"), key: SettingsKey.basketAutoHide, help: L10n.s("Tuck the basket away when it is idle."))
                    SToggleRow(L10n.s("Multi-Basket"), key: SettingsKey.basketMulti, on: true,
                               subtitle: L10n.s("Keep several baskets at once."),
                               help: L10n.s("Call the basket mid-drag and move between baskets."))
                }
                .disabled(!basketEnabled)
            }
            SSection(title: L10n.s("Shortcuts"), subtitle: basketEnabled ? shortcutsHelp : offNote, trailingSpace: 0) {
                SCard {
                    SButtonRow(title: L10n.s("Basket shortcuts"), button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .basket }
                    SButtonRow(title: L10n.s("Multi-Basket shortcuts"), button: L10n.s("Set up"), chevron: true) { model.shortcutSheet = .multiBasket }
                }
                .disabled(!basketEnabled)
            }
        }
    }
}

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
            SComingLaterNotice(notice: ComingLater.lockScreen)
                .padding(.bottom, 18)
            Group {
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
            // No reader exists for any lock.* key; the rows are kept for later
            // but must not offer a switch that pretends to do something.
            .disabled(true)
            .opacity(0.6)
        }
    }
}

// MARK: - Shortcuts

/// The toolbar's All / Assigned / Unassigned choice, kept under
/// `settings.shortcuts.filter`. A shortcut counts as assigned once it has a
/// recorded key combo — its own default or one the owner set. Pure so the
/// filter rule is testable without a view.
enum ShortcutListFilter {
    static let key = "settings.shortcuts.filter"

    static func matches(_ filter: String, assigned: Bool) -> Bool {
        switch filter {
        case "Assigned": assigned
        case "Unassigned": !assigned
        default: true
        }
    }
}

struct ShortcutsPane: View {
    @EnvironmentObject private var model: SettingsModel
    @ObservedObject private var launcher = LauncherCenter.shared
    @ObservedObject private var center = ShortcutCenter.shared
    /// The same key the toolbar menu writes, so the list and the menu agree.
    @AppStorage(ShortcutListFilter.key, store: .droppy) private var filter = "All"

    private var filteredActions: [ShortcutAction] {
        ShortcutAction.allCases.filter {
            ShortcutListFilter.matches(filter, assigned: center.combos[$0] != nil)
        }
    }

    var body: some View {
        SPage {
            SHero(route: .shortcuts, subtitle: "All of Droppy’s key combinations, together.")
            SSection(title: "Shortcuts", trailingSpace: 0) {
                VStack(spacing: 10) {
                    SCard { SLinkRow(title: "Shelf", subtitle: "Open the shelf at a chosen widget.", iconRoute: .shelf) { model.shortcutSheet = .shelf } }
                    SCard { SLinkRow(title: "Basket", subtitle: "Call the basket mid-drag and move between baskets.", iconRoute: .basket) { model.shortcutSheet = .basket } }
                    SCard { SLinkRow(title: "Clipboard", subtitle: "Open your history and act on what’s selected.", iconRoute: .clipboard) { model.shortcutSheet = .clipboard } }
                }
            }
            SSection(title: L10n.s("All shortcuts"), subtitle: L10n.s("Filtered by the toolbar menu: All, Assigned or Unassigned.")) {
                SCard {
                    if filteredActions.isEmpty {
                        SRow(title: L10n.s("Nothing here"), subtitle: L10n.s("No shortcut matches this filter.")) { EmptyView() }
                    } else {
                        ForEach(filteredActions) { action in
                            SRow(title: action.title, subtitle: action.group.title) {
                                ShortcutField(target: .action(action))
                            }
                        }
                    }
                }
            }
            SSection(title: "Pulse launcher", subtitle: "A keyboard-first search across apps, files and settings.") {
                SCard {
                    SRow(title: "Enable Pulse", subtitle: "Stays off until you turn it on.", symbol: "bolt.horizontal.circle") {
                        Toggle("", isOn: Binding(
                            get: { launcher.isEnabled },
                            set: { launcher.setEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    SRow(title: "Open Pulse", subtitle: "Global shortcut; needs Pulse enabled.", symbol: "command") {
                        ShortcutField(target: .launcher)
                    }
                    if let failure = launcher.registrationFailure {
                        SRow(title: "Shortcut unavailable", subtitle: failure, symbol: "exclamationmark.triangle")
                            { EmptyView() }
                    }
                }
            }
        }
    }
}

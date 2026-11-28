import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    var body: some View {
        SPinnedPage(caption: L10n.s("Now Playing")) {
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
            SSection(title: L10n.s("Available now"), subtitle: L10n.s("These controls work in this build."), trailingSpace: 12) {
                SCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.s("Lock-style Now Playing"))
                            .font(DroppyUI.font(12, .semibold))
                        Text(L10n.s("macOS does not expose the secure lock screen to public APIs. Droppy opens a full-screen Now Playing surface instead."))
                            .font(DroppyUI.font(9))
                            .foregroundStyle(DroppyUI.textSecondary)
                        HStack {
                            Button(L10n.s("Open Now Playing lock view")) { NowPlayingLockWindowController.shared.show() }
                            Spacer()
                            Toggle(L10n.s("Lid-closed awake"), isOn: Binding(
                                get: { AwakeService.shared.isLidClosedActive },
                                set: { AwakeService.shared.setLidClosedActive($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        Text(L10n.s("Auto-off below 25% battery when not charging. Thermal behaviour needs physical owner validation."))
                            .font(DroppyUI.font(8))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
            SComingLaterNotice(notice: ComingLater.lockScreen)
                .padding(.bottom, 18)
            SSection(title: L10n.s("Design preview — coming later"), subtitle: L10n.s("Everything below is disabled because this build does not draw on the secure lock screen."), trailingSpace: 11) { EmptyView() }
            Group {
                VStack(spacing: 10) {
                    SCard {
                        SToggleRow(L10n.s("High Alert"), key: "lock.highAlert", on: true)
                        SToggleRow(L10n.s("Fullscreen animated artwork"), key: "lock.artwork", on: true)
                    }
                    SCard { SLinkRow(title: L10n.s("Now Playing"), subtitle: L10n.s("The media card on the lock screen and its position.")) }
                }
                .padding(.bottom, 29)
                SSection(title: L10n.s("Edge sliders")) {
                    SCard {
                        SToggleRow(L10n.s("Volume slider"), key: "lock.volume", on: true, help: L10n.s("Slide along the edge to change volume."), symbol: "speaker.wave.2.fill")
                        SToggleRow(L10n.s("Brightness slider"), key: "lock.brightness", on: true, help: L10n.s("Slide along the edge to change brightness."), symbol: "sun.max.fill")
                    }
                }
                SSection(title: L10n.s("Behavior")) {
                    SCard {
                        SToggleRow(L10n.s("Keep visible during screensaver"), key: "lock.screensaver", help: L10n.s("Stay on screen while the screensaver runs."))
                        SSliderRow(L10n.s("Keep screen awake"), key: "lock.awake", range: 0...60, initial: 0, snap: 5) { value in
                            value == 0 ? L10n.s("Off") : "\(Int(value))m"
                        }
                    }
                }
                SSection(title: L10n.s("Widget backgrounds")) {
                    SCard {
                        SToggleRow(L10n.s("Darker timer background"), key: "lock.darkTimer", symbol: "circle.lefthalf.filled")
                        SToggleRow(L10n.s("Darker high alert background"), key: "lock.darkAlert", symbol: "circle.lefthalf.filled")
                    }
                }
                SSection(title: L10n.s("Small widgets"), trailingSpace: 0) {
                    SCard { SToggleRow(L10n.s("Status widgets row"), key: "lock.statusRow", help: L10n.s("Battery and connection icons in one row."), symbol: "square.grid.2x2.fill") }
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
            SHero(route: .shortcuts, subtitle: L10n.s("All of Droppy’s key combinations, together."))
            SSection(title: L10n.s("Shortcuts"), trailingSpace: 0) {
                VStack(spacing: 10) {
                    SCard { SLinkRow(title: L10n.s("Shelf"), subtitle: L10n.s("Open the shelf at a chosen widget."), iconRoute: .shelf) { model.shortcutSheet = .shelf } }
                    SCard { SLinkRow(title: L10n.s("Basket"), subtitle: L10n.s("Call the basket mid-drag and move between baskets."), iconRoute: .basket) { model.shortcutSheet = .basket } }
                    SCard { SLinkRow(title: L10n.s("Clipboard"), subtitle: L10n.s("Open your history and act on what’s selected."), iconRoute: .clipboard) { model.shortcutSheet = .clipboard } }
                }
            }
            SSection(title: L10n.s("All shortcuts"), subtitle: L10n.s("Filtered by the toolbar menu: All, Assigned or Unassigned.")) {
                SCard {
                    if filteredActions.isEmpty {
                        SRow(title: L10n.s("Nothing here"), subtitle: L10n.s("No shortcut matches this filter.")) { EmptyView() }
                    } else {
                        ForEach(filteredActions) { action in
                            SRow(title: action.title,
                                 subtitle: ShortcutCenter.rowSubtitle(for: action,
                                                                      combos: center.combos,
                                                                      refused: center.refused)) {
                                ShortcutField(target: .action(action))
                            }
                        }
                    }
                }
            }
            SSection(title: L10n.s("Pulse launcher"), subtitle: L10n.s("A keyboard-first search across apps, files and settings.")) {
                SCard {
                    SRow(title: L10n.s("Enable Pulse"), subtitle: L10n.s("Stays off until you turn it on."), symbol: "bolt.horizontal.circle") {
                        Toggle("", isOn: Binding(
                            get: { launcher.isEnabled },
                            set: { launcher.setEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    SRow(title: L10n.s("Open Pulse"), subtitle: L10n.s("Global shortcut; needs Pulse enabled."), symbol: "command") {
                        ShortcutField(target: .launcher)
                    }
                    if let advisory = launcher.hotkeyAdvisories.first {
                        SRow(title: L10n.s("Shortcut conflict"), subtitle: advisory.message,
                             symbol: "exclamationmark.triangle") { EmptyView() }
                    }
                    if let failure = launcher.registrationFailure {
                        SRow(title: L10n.s("Shortcut unavailable"), subtitle: failure, symbol: "exclamationmark.triangle")
                            { EmptyView() }
                    }
                }
            }
        }
    }
}

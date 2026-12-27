import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    @ObservedObject private var awake = AwakeService.shared

    var body: some View {
        SPinnedPage(caption: L10n.s("Now Playing")) {
            DroppyUI.Palette.lockScreenBlue
                // Follow a narrower detail column instead of clipping the
                // banner at a hard 704pt.
                .frame(maxWidth: SettingsMetrics.contentWidth)
                .frame(height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(14)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(DroppyUI.Opacity.a12), in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous).strokeBorder(.white.opacity(DroppyUI.Opacity.a22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        } content: {
            SSection(title: L10n.s("Available now"), subtitle: L10n.s("These controls work in this build."), trailingSpace: 12) {
                SCard {
                    SRow(title: L10n.s("Lock-style Now Playing"),
                         subtitle: L10n.s("macOS does not expose the secure lock screen to public APIs. Droppy opens a full-screen Now Playing surface instead.")) {
                        SSetUp(label: L10n.s("Open Now Playing lock view"), chevron: false) {
                            NowPlayingLockWindowController.shared.show()
                        }
                    }
                    SRow(title: L10n.s("Lid-closed awake"),
                         subtitle: L10n.s("Auto-off below 25% battery when not charging. Thermal behaviour needs physical owner validation.")) {
                        SSwitch(isOn: Binding(
                            get: { awake.isLidClosedActive },
                            set: { awake.setLidClosedActive($0) }
                        ), label: L10n.s("Lid-closed awake"))
                        .accessibilityLabel(L10n.s("Lid-closed awake"))
                    }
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
                    SCard {
                        // A disabled row still has to be seen; the old link
                        // drew nothing because it had no destination.
                        SRow(title: L10n.s("Now Playing"), subtitle: L10n.s("The media card on the lock screen and its position.")) {
                            Image(systemName: "lock.fill")
                                .font(DroppyUI.systemFont(.s11))
                                .foregroundStyle(SettingsMetrics.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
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
            // but must not offer a switch that pretends to do something. The
            // section subtitle says why, so the labels stay readable instead of
            // fading the whole preview to grey.
            .disabled(true)
        }
    }
}

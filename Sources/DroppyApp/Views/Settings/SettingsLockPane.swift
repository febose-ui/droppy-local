import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    var body: some View {
        SPinnedPage(caption: L10n.s("Now Playing")) {
            DroppyUI.Palette.lockScreenBlue
                .frame(width: SettingsMetrics.contentWidth, height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(DroppyUI.Space.l)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        } content: {
            SSection(title: L10n.s("Available now"), subtitle: L10n.s("These controls work in this build."), trailingSpace: 12) {
                SCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.s("Lock-style Now Playing"))
                            .font(DroppyUI.emphasisFont(.semibold))
                        Text(L10n.s("macOS does not expose the secure lock screen to public APIs. Droppy opens a full-screen Now Playing surface instead."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                        HStack {
                            Button(L10n.s("Open Now Playing lock view")) { NowPlayingLockWindowController.shared.show() }
                            Spacer()
                            Toggle(L10n.s("Lid-closed awake"), isOn: Binding(
                                get: { AwakeService.shared.isLidClosedActive },
                                set: { AwakeService.shared.setLidClosedActive($0) }
                            ))
                            .toggleStyle(DroppySwitchStyle(showsLabel: true, accessibilityLabel: L10n.s("Lid-closed awake")))
                            .accessibilityLabel(L10n.s("Lid-closed awake"))
                        }
                        Text(L10n.s("Auto-off below 25% battery when not charging. Thermal behaviour needs physical owner validation."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .padding(.horizontal, DroppyUI.Space.l)
                    .padding(.vertical, DroppyUI.Space.ml)
                }
            }
            SComingLaterNotice(notice: ComingLater.lockScreen)
                .padding(.bottom, 18)
            SSection(title: L10n.s("Design preview — coming later"), subtitle: L10n.s("Ideas being explored, not settings in this build."), trailingSpace: 11) {
                SCard {
                    SRow(title: L10n.s("High Alert and animated artwork"), subtitle: L10n.s("A fuller media card with a stronger alert state.")) { EmptyView() }
                    SRow(title: L10n.s("Edge sliders"), subtitle: L10n.s("Volume and brightness along the screen edge.")) { EmptyView() }
                    SRow(title: L10n.s("Small widgets"), subtitle: L10n.s("Timer, battery and connection status in the lock-style surface.")) { EmptyView() }
                }
            }
        }
    }
}

import SwiftUI

@MainActor
final class DisplaySummary: ObservableObject {
    @Published var count: Int = NSScreen.screens.count
}

/// The menu-bar popup is now the home of the Command Center tile board. The
/// three callbacks supplied by AppDelegate are unchanged, so setupPanels()
/// keeps compiling; appearance and preferences live in the Settings window and
/// stay one click away through the gear.
struct MenuBarPopupView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var displays: DisplaySummary
    @ObservedObject private var shortcuts = ShortcutCenter.shared
    @ObservedObject private var stats = SystemStatsService.shared
    @ObservedObject private var l10n = L10n.shared
    let onShowNotch: () -> Void
    let onQuit: () -> Void
    var onOpenSettings: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            preview
            CommandCenterBoard(store: store)
            statsStrip
            footer
        }
        .buttonStyle(DroppyPressStyle())
        .foregroundStyle(DroppyUI.text)
        .id(l10n.revision)
        .padding(14)
        .frame(width: 360)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DroppyUI.window)
        }
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(DroppyUI.strokeStrong, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: store.menuIcon.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(store.accentColor)
                .frame(width: 38, height: 38)
                .background(store.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text("Your island").font(DroppyUI.font(16, .semibold)).tracking(-0.4)
                Text("A little space for your day.")
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            Spacer()
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 30, height: 30)
                    .modifier(HoverRowStyle(radius: 10))
            }
            .help("Settings")
            .accessibilityLabel("Open settings")
            Button(action: onShowNotch) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .modifier(HoverRowStyle(radius: 10))
            }
            .help("Open island · \(shortcuts.combos[.toggleIsland]?.display ?? "No shortcut")")
            .accessibilityLabel("Open island")
        }
    }

    /// The live pill preview is kept exactly as it was: it is the one glance at
    /// the island's current finish and pinned note from the menu bar.
    private var preview: some View {
        Button(action: onShowNotch) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Label("LIVE PREVIEW", systemImage: "circle.fill")
                        .font(DroppyUI.font(8, .semibold)).tracking(1)
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer()
                    Text(store.finish.name).font(DroppyUI.font(9)).foregroundStyle(DroppyUI.textSecondary)
                }
                HStack(spacing: 7) {
                    Image(systemName: store.pinnedNote == nil ? "sparkles" : "pin.fill")
                        .foregroundStyle(store.accentColor)
                    Text(store.pinnedNote?.text ?? "Room for what matters")
                        .lineLimit(1)
                        .font(DroppyUI.font(11, .medium))
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(DroppyUI.font(10, .medium).monospacedDigit())
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                }
                .padding(12)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(DroppyUI.stroke, lineWidth: 1) }
            }
            .padding(14)
            .background(IslandBackground(finish: store.finish, cornerRadius: 16, tint: store.accentColor))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(DroppyUI.stroke, lineWidth: 1) }
        }
        .modifier(HoverSheen(radius: 16, amount: 0.05))
        .help("Open island")
    }

    /// A thin real-state strip. It no longer owns a whole card; the board is
    /// the popup's main content.
    private var statsStrip: some View {
        HStack(spacing: 8) {
            if stats.battery.hasBattery {
                HStack(spacing: 4) {
                    Image(systemName: stats.battery.symbolName)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textSecondary)
                    Text("\(stats.battery.level)%")
                        .font(DroppyUI.font(9, .semibold))
                        .monospacedDigit()
                }
            }
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(store.accentColor)
                Text("\(Int((stats.cpuUsageFraction * 100).rounded()))% CPU")
                    .font(DroppyUI.font(9, .semibold))
                    .monospacedDigit()
            }
            HStack(spacing: 4) {
                Image(systemName: "memorychip")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color(hex: "#64D2FF"))
                Text(stats.memory.formatted)
                    .font(DroppyUI.font(9, .semibold))
            }
            Spacer(minLength: 2)
        }
        .font(DroppyUI.font(9))
        .foregroundStyle(DroppyUI.textSecondary)
        .frame(height: 16)
    }

    private var footer: some View {
        HStack {
            Label("\(displays.count) display\(displays.count == 1 ? "" : "s")", systemImage: "display")
            Spacer()
            Text(shortcuts.combos[.toggleIsland].map { "\($0.display) to open" } ?? "Open from the menu bar")
            Spacer()
            Button("Settings…", action: onOpenSettings)
                .foregroundStyle(DroppyUI.textSecondary)
            Button("Quit", action: onQuit)
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .font(DroppyUI.font(9))
        .foregroundStyle(DroppyUI.textTertiary)
    }
}

import SwiftUI

@MainActor
final class DisplaySummary: ObservableObject {
    @Published var count: Int = NSScreen.screens.count
}

struct MenuBarPopupView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var displays: DisplaySummary
    @ObservedObject private var shortcuts = ShortcutCenter.shared
    @ObservedObject private var stats = SystemStatsService.shared
    let onShowNotch: () -> Void
    let onQuit: () -> Void
    var onOpenSettings: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                Button(action: onShowNotch) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .modifier(HoverRowStyle(radius: 10))
                }
                .help("Open island · \(shortcuts.combos[.toggleIsland]?.display ?? "No shortcut")")
                .accessibilityLabel("Open island")
            }

            preview

            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("APPEARANCE", detail: "Make it yours")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Accent colour").font(DroppyUI.font(11, .medium))
                    HStack(spacing: 2) {
                        ForEach(DroppyPalette.presets, id: \.self) { hex in
                            Button {
                                withAnimation(.easeInOut(duration: 0.25)) { store.accentHex = hex }
                            } label: {
                                Circle()
                                    .fill(DroppyPalette.color(hex))
                                    .frame(width: 16, height: 16)
                                    .padding(3)
                                    .overlay {
                                        Circle().strokeBorder(store.accentHex == hex ? DroppyUI.text : .clear, lineWidth: 1.5)
                                    }
                                    .contentShape(Circle())
                            }
                            .help(hex)
                            .accessibilityLabel("Accent " + hex)
                            .accessibilityAddTraits(store.accentHex == hex ? .isSelected : [])
                        }
                    }
                }
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
                VStack(alignment: .leading, spacing: 9) {
                    Text("Surface").font(DroppyUI.font(11, .medium))
                    HStack(spacing: 8) {
                        ForEach(IslandFinish.allCases) { finish in
                            finishChoice(finish)
                        }
                    }
                }
                HStack {
                    Text("Menu icon").font(DroppyUI.font(11, .medium))
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(IslandMenuIcon.allCases) { icon in
                            Button {
                                withAnimation(.easeInOut(duration: 0.25)) { store.menuIcon = icon }
                            } label: {
                                Image(systemName: icon.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(store.menuIcon == icon ? DroppyUI.text : DroppyUI.textSecondary)
                                    .frame(width: 34, height: 28)
                                    .background(store.menuIcon == icon ? store.accentColor.opacity(0.22) : .clear,
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .help(icon.name)
                            .accessibilityLabel(icon.name)
                            .accessibilityAddTraits(store.menuIcon == icon ? .isSelected : [])
                        }
                    }
                    .padding(3)
                    .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
            .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(DroppyUI.stroke, lineWidth: 1) }

            VStack(spacing: 10) {
                preference("pin.fill", title: "Pinned note", subtitle: "Keep an important thought in view.", value: $store.showPinnedNote)
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
                preference("hand.point.up.left.fill", title: "Hover to expand", subtitle: "Open automatically when resting on the notch.", value: $store.hoverToExpand)
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
                preference("cup.and.saucer.fill", title: "Stay awake", subtitle: "Prevent your Mac and display from sleeping.", value: $store.stayAwakeEnabled)
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
                preference("arrow.clockwise", title: "Launch at login", subtitle: "Start Droppy automatically when you log in.", value: $store.launchAtLogin)
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
                preference("speaker.wave.2.fill", title: "Interface sounds", subtitle: "A little feedback as you go.", value: $store.soundEnabled)
            }
            .padding(13)
            .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DroppyUI.stroke, lineWidth: 1) }

            if stats.battery.hasBattery || stats.cpuUsageFraction > 0 {
                HStack(spacing: 8) {
                    if stats.battery.hasBattery {
                        HStack(spacing: 5) {
                            Image(systemName: stats.battery.symbolName)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textSecondary)
                            Text("\(stats.battery.level)%")
                                .font(DroppyUI.font(9, .semibold))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Color.white.opacity(0.04), in: Capsule())
                        .overlay { Capsule().strokeBorder(DroppyUI.stroke, lineWidth: 0.8) }
                    }
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(store.accentColor)
                        Text("\(Int((stats.cpuUsageFraction * 100).rounded()))% CPU")
                            .font(DroppyUI.font(9, .semibold))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Color.white.opacity(0.04), in: Capsule())
                    .overlay { Capsule().strokeBorder(DroppyUI.stroke, lineWidth: 0.8) }

                    HStack(spacing: 5) {
                        Image(systemName: "memorychip")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color(hex: "#64D2FF"))
                        Text(stats.memory.formatted)
                            .font(DroppyUI.font(9, .semibold))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Color.white.opacity(0.04), in: Capsule())
                    .overlay { Capsule().strokeBorder(DroppyUI.stroke, lineWidth: 0.8) }

                    Spacer()
                }
                .font(DroppyUI.font(9))
                .foregroundStyle(DroppyUI.textSecondary)
            }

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
        .buttonStyle(DroppyPressStyle())
        .foregroundStyle(DroppyUI.text)
        .padding(18)
        .frame(width: 360)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DroppyUI.window)
        }
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(DroppyUI.strokeStrong, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .preferredColorScheme(.dark)
    }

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

    private func sectionTitle(_ title: String, detail: String) -> some View {
        HStack {
            Text(title).font(DroppyUI.font(8, .semibold)).tracking(1.2)
            Spacer()
            Text(detail).font(DroppyUI.font(9))
        }
        .foregroundStyle(DroppyUI.textSecondary)
    }

    private func finishChoice(_ finish: IslandFinish) -> some View {
        let selected = store.finish == finish
        let title = finish.shortName
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { store.finish = finish }
        } label: {
            VStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(finish == .dynamic ? Color(hex: "#1A1A1E") : .black)
                    .frame(width: 37, height: 17)
                    .overlay {
                        // Glass shows as the accent coming through: from the
                        // lower half for Dynamic, all the way up for Liquid.
                        if finish.isGlass {
                            LinearGradient(
                                stops: [
                                    .init(color: store.accentColor.opacity(finish == .liquid ? 0.35 : 0), location: 0),
                                    .init(color: store.accentColor.opacity(finish == .liquid ? 0.45 : 0), location: 0.4),
                                    .init(color: store.accentColor.opacity(0.6), location: 1),
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(DroppyUI.strokeStrong, lineWidth: 1) }
                Text(title).font(DroppyUI.font(10, selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .background(selected ? store.accentColor.opacity(0.12) : DroppyUI.cardSunken,
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(selected ? store.accentColor.opacity(0.7) : DroppyUI.stroke, lineWidth: 1)
            }
        }
        .accessibilityLabel(finish.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preference(_ icon: String, title: String, subtitle: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(value.wrappedValue ? store.accentColor : DroppyUI.textSecondary)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DroppyUI.font(11, .medium))
                Text(subtitle).font(DroppyUI.font(9)).foregroundStyle(DroppyUI.textSecondary)
            }
            Spacer()
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(store.accentColor)
        }
    }
}

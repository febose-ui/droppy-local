import SwiftUI

@MainActor
final class DisplaySummary: ObservableObject {
    @Published var count: Int = NSScreen.screens.count
}

/// The menu-bar popup is now the home of the Command Center tile board. The
/// three callbacks supplied by AppDelegate are unchanged, so the lazy menu
/// panel keeps the same presentation contract; appearance and preferences
/// live in the Settings window and stay one click away through Settings….
@MainActor
struct MenuBarPopupView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var displays: DisplaySummary
    @ObservedObject var recipeStore: DropRecipeStore
    @ObservedObject var recipeSession: DropRecipeSession
    @ObservedObject private var shortcuts: ShortcutCenter
    private let stats: SystemStatsService
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject var presentation: CommandCenterPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onShowNotch: () -> Void
    let onQuit: () -> Void
    var onOpenSettings: () -> Void = {}
    var onBoardHeightChange: ((CGFloat) -> Void)? = nil
    var onOpenDropRecipes: () -> Void = {}
    private let commandCenterModel: CommandCenterModel?
    var commandCenterPage: CommandCenterPage = .playback

    @MainActor init(store: DroppyStore,
         displays: DisplaySummary,
         recipeStore: DropRecipeStore? = nil,
         recipeSession: DropRecipeSession? = nil,
         shortcuts: ShortcutCenter? = nil,
         stats: SystemStatsService? = nil,
         commandCenterModel: CommandCenterModel? = nil,
         commandCenterPage: CommandCenterPage = .playback,
         presentation: CommandCenterPresentation = CommandCenterPresentation(),
         onShowNotch: @escaping () -> Void,
         onQuit: @escaping () -> Void,
         onOpenSettings: @escaping () -> Void = {},
         onBoardHeightChange: ((CGFloat) -> Void)? = nil,
         onOpenDropRecipes: @escaping () -> Void = {}) {
        _store = ObservedObject(wrappedValue: store)
        _displays = ObservedObject(wrappedValue: displays)
        _recipeStore = ObservedObject(wrappedValue: recipeStore ?? .shared)
        _recipeSession = ObservedObject(wrappedValue: recipeSession ?? .shared)
        _shortcuts = ObservedObject(wrappedValue: shortcuts ?? .shared)
        self.stats = stats ?? .shared
        _presentation = ObservedObject(wrappedValue: presentation)
        self.onShowNotch = onShowNotch
        self.onQuit = onQuit
        self.onOpenSettings = onOpenSettings
        self.onBoardHeightChange = onBoardHeightChange
        self.onOpenDropRecipes = onOpenDropRecipes
        self.commandCenterModel = commandCenterModel
        self.commandCenterPage = commandCenterPage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            preview
            CommandCenterBoard(store: store, onBoardHeightChange: onBoardHeightChange, model: commandCenterModel, initialPage: commandCenterPage)
            dropRecipesRow
            statsStrip
            footer
        }
        .buttonStyle(DroppyPressStyle())
        .foregroundStyle(DroppyUI.text)
        .id(l10n.revision)
        .padding(14)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DroppyUI.window)
        }
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(DroppyUI.strokeStrong, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .scaleEffect(presentation.presented ? 1 : IslandMotion.menuStartScale(reduceMotion: reduceMotion), anchor: .top)
        .opacity(presentation.presented ? 1 : IslandMotion.menuStartOpacity(reduceMotion: reduceMotion))
        .offset(y: presentation.presented ? 0 : IslandMotion.menuHiddenYOffset(reduceMotion: reduceMotion))
        // The hosting view is always the window's size. While a page morph is
        // shorter than that final size, keep the visual card attached to the
        // menu bar instead of letting SwiftUI centre it in the transparent slack.
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            DroppyUI.updateTypeScale(dynamicTypeSize)
            withAnimation(IslandMotion.menuPresentationAnimation(reduceMotion: reduceMotion)) {
                presentation.presented = true
            }
        }
        .onChange(of: dynamicTypeSize) { _, size in
            DroppyUI.updateTypeScale(size)
        }
        .preferredColorScheme(.dark)
    }

    private var openShortcutSummary: String {
        shortcuts.combos[.toggleIsland].map { L10n.f("%@ to open", $0.display) } ?? L10n.s("Open from the menu bar")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: store.menuIcon.symbol)
                .font(DroppyUI.font(17, .medium))
                .foregroundStyle(store.accentColor)
                .frame(width: 34, height: 34)
                .background(store.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Your island"))
                    .font(DroppyUI.titleFont(.semibold))
                    .tracking(-0.3)
                    .accessibilityAddTraits(.isHeader)
                Text(openShortcutSummary)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onShowNotch) {
                HStack(spacing: 5) {
                    Text(L10n.s("Open island"))
                        .font(DroppyUI.bodyFont(.semibold))
                    Image(systemName: "arrow.up.right")
                        .font(DroppyUI.bodyFont(.bold))
                }
                .foregroundStyle(DroppyUI.text)
                .padding(.horizontal, 10)
                .frame(minWidth: 74, minHeight: 30)
                .background(store.accentColor.opacity(0.24), in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(store.accentColor.opacity(0.48), lineWidth: 1)
                }
                .clipShape(Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
            }
            .modifier(HoverSheen(radius: 99, amount: 0.08))
            .help(L10n.f("Open island · %@", shortcuts.combos[.toggleIsland]?.display ?? L10n.s("No shortcut")))
            .accessibilityLabel(L10n.s("Open island"))
            .accessibilityValue(openShortcutSummary)
        }
    }

    /// The live pill preview is kept exactly as it was: it is the one glance at
    /// the island's current finish and pinned note from the menu bar.
    private var preview: some View {
        let noteText = store.pinnedNote?.text ?? L10n.s("Room for what matters")
        return Button(action: onShowNotch) {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.accentColor)
                        .frame(width: 5, height: 5)
                    Text(L10n.s("LIVE PREVIEW"))
                        .font(DroppyUI.captionFont(.semibold)).tracking(1)
                        .foregroundStyle(DroppyUI.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 6)
                    Text(store.finish.name)
                        .font(DroppyUI.captionFont(.medium))
                        .foregroundStyle(DroppyUI.text.opacity(0.72))
                        .lineLimit(1)
                }
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: store.pinnedNote == nil ? "sparkles" : "pin.fill")
                        .foregroundStyle(store.accentColor)
                        .padding(.top, 1)
                    Text(noteText)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .font(DroppyUI.bodyFont(.medium))
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(DroppyUI.bodyFont(.medium).monospacedDigit())
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                    .fixedSize()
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
        .help(L10n.s("Open island"))
        .accessibilityLabel(L10n.s("Open island"))
        .accessibilityValue(noteText)
    }

    /// Everyday entry point for Drop Recipes. Reads only in-memory session and
    /// store state so opening the menu-bar popup performs zero disk I/O.
    private var dropRecipesRow: some View {
        let status = recipeSession.menuStatus
        return Button(action: onOpenDropRecipes) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(dropRecipesTint(status))
                    .frame(width: 28, height: 28)
                    .background(dropRecipesTint(status).opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Drop Recipes"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(dropRecipesSubtitle(status))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                if hasActiveDropRecipesIndicator(status) {
                    Circle()
                        .fill(dropRecipesTint(status))
                        .frame(width: 6, height: 6)
                }
                Image(systemName: "chevron.right")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
        }
        .modifier(HoverSheen(radius: 12, amount: 0.05))
        .help(L10n.s("Open Drop Recipes"))
        .accessibilityLabel(L10n.f("Drop Recipes: %@", dropRecipesSubtitle(status)))
    }

    private func dropRecipesTint(_ status: DropRecipeSession.MenuStatus) -> Color {
        switch status {
        case .running: DroppyUI.mint
        case .finished(_, _, let failed, let cancelled): (cancelled || failed > 0) ? DroppyUI.amber : DroppyUI.mint
        case .staged, .stopped: DroppyUI.amber
        case .idle: DroppyUI.mint
        }
    }

    private func hasActiveDropRecipesIndicator(_ status: DropRecipeSession.MenuStatus) -> Bool {
        switch status {
        case .idle: false
        case .staged, .running, .finished, .stopped: true
        }
    }

    private func dropRecipesSubtitle(_ status: DropRecipeSession.MenuStatus) -> String {
        switch status {
        case .running(let name, let completed, let total):
            return L10n.f("Running %@ · %lld of %lld", name, completed, total)
        case .finished(let name, let succeeded, let failed, let cancelled):
            if cancelled {
                return L10n.f("%@ cancelled · %lld saved", name, succeeded)
            }
            if failed > 0 {
                return L10n.f("%@ finished · %lld saved, %lld failed", name, succeeded, failed)
            }
            return L10n.f("%@ complete · %lld saved", name, succeeded)
        case .stopped(let name, let notAttempted):
            return L10n.f("%@ stopped · %lld not run", name, notAttempted)
        case .staged(let name, let count):
            return L10n.f("%@ · %lld files staged", name, count)
        case .idle(let count, let selectedName, let needsDestination):
            guard count > 0, let selectedName else {
                return L10n.s("No saved recipes yet")
            }
            if needsDestination {
                return L10n.f("%@ · Set folder in Settings", selectedName)
            }
            return L10n.f("%@ · Ready to run", selectedName)
        }
    }

    private var statsStrip: some View {
        MenuBarStatsStrip(stats: stats, accentColor: store.accentColor)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Label(displays.count == 1 ? L10n.f("%lld display", displays.count) : L10n.f("%lld displays", displays.count), systemImage: "display")
                .font(DroppyUI.font(DroppyUI.TextSize.body, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            soundButton
            utilityButton(
                title: L10n.s("Settings…"),
                action: onOpenSettings,
                accessibilityLabel: L10n.s("Open settings")
            )
            utilityButton(
                title: L10n.s("Quit"),
                action: onQuit,
                accessibilityLabel: L10n.s("Quit Droppy Local")
            )
        }
        .frame(minHeight: 30)
        .padding(.top, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5)
        }
    }

    /// The app's feedback sounds, the same flag `DroppyStore.playFeedback`
    /// reads. Kept beside Settings and Quit so the popup has one actions row.
    private var soundButton: some View {
        Button { store.soundEnabled.toggle() } label: {
            Image(systemName: store.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(store.soundEnabled ? DroppyUI.text.opacity(0.8) : DroppyUI.textTertiary)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .modifier(HoverSheen(radius: 7, amount: 0.06))
        .accessibilityLabel(L10n.s("Sound effects"))
        .accessibilityValue(L10n.s(store.soundEnabled ? "On" : "Off"))
        .help(L10n.f("%@ · %@", L10n.s("Sound effects"), L10n.s(store.soundEnabled ? "On" : "Off")))
    }

    private func utilityButton(title: String, action: @escaping () -> Void, accessibilityLabel: String) -> some View {
        Button(title, action: action)
            .font(DroppyUI.font(DroppyUI.TextSize.body, .medium))
            .foregroundStyle(DroppyUI.text.opacity(0.8))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .modifier(HoverSheen(radius: 7, amount: 0.06))
            .accessibilityLabel(accessibilityLabel)
            .help(accessibilityLabel)
    }
}

/// Isolated stats observer so periodic CPU/RAM ticks only redraw this 1-line strip
/// rather than the entire Command Center popup.
private struct MenuBarStatsStrip: View {
    @ObservedObject var stats: SystemStatsService
    let accentColor: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let cpuPercent = Int((stats.cpuUsageFraction * 100).rounded())
        Group {
            if DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: dynamicTypeSize)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        batteryItem
                        cpuItem(percent: cpuPercent)
                        Spacer(minLength: 2)
                    }
                    HStack(spacing: 12) {
                        memoryItem
                        Spacer(minLength: 2)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    batteryItem
                    cpuItem(percent: cpuPercent)
                    memoryItem
                    Spacer(minLength: 2)
                }
            }
        }
        .font(DroppyUI.bodyFont(.semibold))
        .foregroundStyle(DroppyUI.text.opacity(0.68))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.s("System status"))
        .accessibilityValue(statsAccessibilityValue(cpuPercent: cpuPercent))
    }

    @ViewBuilder
    private var batteryItem: some View {
        if stats.battery.hasBattery {
            statItem(
                icon: stats.battery.symbolName,
                tint: stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textSecondary,
                text: "\(stats.battery.level)%"
            )
        }
    }

    private func cpuItem(percent: Int) -> some View {
        statItem(
            icon: "cpu",
            tint: accentColor,
            text: L10n.f("%lld%% CPU", percent)
        )
    }

    private var memoryItem: some View {
        statItem(
            icon: "memorychip",
            tint: DroppyUI.activity,
            text: stats.memory.formatted
        )
    }

    private func statItem(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint)
            Text(text)
                .monospacedDigit()
        }
    }

    private func statsAccessibilityValue(cpuPercent: Int) -> String {
        var parts: [String] = []
        if stats.battery.hasBattery {
            parts.append(
                stats.battery.isCharging
                    ? L10n.f("Battery %lld percent, charging", stats.battery.level)
                    : L10n.f("Battery %lld percent", stats.battery.level)
            )
        }
        parts.append(L10n.f("CPU %lld%%", cpuPercent))
        parts.append(L10n.f("Memory %@", stats.memory.formatted))
        return parts.joined(separator: ", ")
    }
}

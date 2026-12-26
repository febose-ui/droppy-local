import SwiftUI

/// Lightweight in-memory TTL cache of local UsageReports per time window so
/// reopening the Usage tab or switching ranges never re-scans JSONL logs unnecessarily.
@MainActor
enum IslandUsageReportCache {
    static var entries: [UsageWindow: (report: UsageReport, fetchedAt: Date)] = [:]
    static let ttl: TimeInterval = 30

    static func freshReport(for window: UsageWindow, now: Date = Date()) -> UsageReport? {
        guard let entry = entries[window], now.timeIntervalSince(entry.fetchedAt) < ttl else {
            return nil
        }
        return entry.report
    }

    static func store(_ report: UsageReport, for window: UsageWindow, now: Date = Date()) {
        entries[window] = (report, now)
    }
}

/// Usage & Limits in the notch: CLIProxyAPI account quotas first, the local
/// report from this Mac quieter below. Quotas are fetched strictly when the
/// owner presses Refresh (or Connect in Settings): opening the page only
/// re-checks the Keychain flag and shows the cached snapshot. Cached limits
/// stay on screen when a fetch fails, with a freshness line saying how old
/// they are.
struct IslandUsageView: View {
    @ObservedObject var cliProxy: CLIProxyStore
    var island: IslandState?
    @State var window: UsageWindow = .today
    @State var selectedProvider: String? = nil
    @State var report: UsageReport
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.snapshotNow) var snapshotNow
    let previewMode: Bool

    @MainActor
    init(
        island: IslandState? = nil,
        cliProxy: CLIProxyStore? = nil,
        previewReport: UsageReport? = nil
    ) {
        self.island = island
        self.cliProxy = cliProxy ?? .shared
        let hasPreview = previewReport != nil
        self.previewMode = hasPreview
        let initial = previewReport
            ?? IslandUsageReportCache.entries[.today]?.report
            ?? .empty(window: .today)
        _report = State(initialValue: initial)
    }

    var body: some View {
        page
            .environment(\.colorScheme, .dark)
            .task {
                guard !previewMode else { return }
                // Check Keychain status only — never auto-fetches CLIProxyAPI on open.
                await cliProxy.syncKeyStatusOffMain()
            }
            .task(id: window) {
                guard !previewMode else { return }
                await reloadReport(window: window, force: false)
            }
    }

    var page: some View {
        let snapshot = cliProxy.snapshot
        let accounts = snapshot?.accounts ?? []
        let lowest = Self.lowestRemainingPercent(accounts)
        let lowCount = Self.lowQuotaCount(accounts)

        return IslandPageTemplate(
            icon: NotchHUDView.Tab.usage.icon,
            iconTint: NotchHUDView.Tab.usage.tint,
            title: L10n.s("Usage"),
            subtitle: headerSubtitle(snapshot: snapshot, lowCount: lowCount),
            trailingHeader: { headerControls },
            card: { contentBody(snapshot: snapshot, cooling: isQuotaCooldown) }
        )
        .orb(overallMood(snapshot: snapshot, lowest: lowest))
        .tag(
            lowCount > 0 && !DroppyUI.isLargeType(scale: DroppyUI.typeScale) ? L10n.f("%lld low", lowCount) : nil,
            tint: (lowest ?? 100) <= 15 ? DroppyUI.test : DroppyUI.amber
        )
    }

    // MARK: - Header

    /// A local 429 cooldown disables every quota-refresh control on the page.
    var isQuotaCooldown: Bool { cliProxy.isQuotaRefreshCoolingDown }

    /// The subtitle carries the state that matters: connection, account
    /// count, or how many accounts are low. Freshness has its own line below.
    func headerSubtitle(snapshot: CLIProxySnapshot?, lowCount: Int) -> String {
        guard cliProxy.hasKey else { return L10n.s("Not connected") }
        guard let snapshot else {
            if cliProxy.isLoading { return L10n.s("Syncing") }
            return cliProxy.errorMessage == nil ? L10n.s("Ready to refresh") : L10n.s("Failed")
        }
        let accounts = snapshot.accountCountLabel
        guard lowCount > 0 else { return accounts }
        return L10n.f("%@ · %@", accounts, L10n.f("%lld low", lowCount))
    }

    func overallMood(snapshot: CLIProxySnapshot?, lowest: Int?) -> OrbMood {
        if cliProxy.isLoading { return .working }
        // A failed refresh is the first thing to notice; cached limits stay below.
        if cliProxy.errorMessage != nil { return .error }
        if let lowest {
            if lowest <= 10 { return .error }
            if lowest <= 25 { return .waiting }
            return .done
        }
        return snapshot == nil ? .idle : .done
    }

    var headerControls: some View {
        HStack(spacing: 6) {
            Button {
                openUsageSettings()
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Open Usage in Settings"))
            .accessibilityLabel(L10n.s("Open Usage in Settings"))

            // The one manual trigger. Nothing on this page fetches quotas on its own.
            CooldownClock(retryAfter: cliProxy.retryAfter) { cooling, _ in
                Button {
                    triggerManualRefresh()
                } label: {
                    refreshLabel(cooling: cooling)
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(cliProxy.isLoading || previewMode || cooling)
                .opacity(cooling ? 0.5 : 1)
                .help(cooling ? (cliProxy.errorMessage ?? L10n.s("Refresh usage")) : L10n.s("Refresh usage"))
                .accessibilityLabel(L10n.s("Refresh usage"))
                .accessibilityValue(Text(refreshAccessibilityValue(cooling: cooling)))
            }
        }
    }

    @ViewBuilder
    func refreshLabel(cooling: Bool) -> some View {
        HStack(spacing: 4.5) {
            if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
            } else if cooling {
                Image(systemName: "clock.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(cooling ? L10n.s("Cooldown") : refreshButtonTitle)
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(cliProxy.isLoading ? 0.72 : 0.92))
        .padding(.horizontal, 9)
        .frame(minHeight: 22 * DroppyUI.typeScale)
        .background(Color.white.opacity(0.09), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
    }

    var refreshButtonTitle: String {
        if cliProxy.isLoading {
            if cliProxy.totalFetchCount > 0 {
                return L10n.f("%lld/%lld", cliProxy.completedFetchCount, cliProxy.totalFetchCount)
            }
            return L10n.s("Syncing")
        }
        return L10n.s("Refresh")
    }

    func refreshAccessibilityValue(cooling: Bool) -> String {
        if cooling {
            // Deliberately no live seconds here: the button's value must not
            // change every tick while VoiceOver is on it. The cooldown banner
            // carries the countdown.
            return cliProxy.errorMessage ?? L10n.s("Cooling down")
        }
        if cliProxy.isLoading {
            if cliProxy.totalFetchCount > 0 {
                return L10n.f(
                    "Fetching quotas · %lld of %lld",
                    cliProxy.completedFetchCount,
                    cliProxy.totalFetchCount
                )
            }
            return L10n.s("Syncing")
        }
        if let snapshot = cliProxy.snapshot {
            return Self.freshness(forAge: max(0, (snapshotNow ?? Date()).timeIntervalSince(snapshot.fetchedAt))).label
        }
        return cliProxy.errorMessage ?? L10n.s("Ready to refresh")
    }

    func triggerManualRefresh() {
        guard !previewMode, !cliProxy.isQuotaRefreshCoolingDown else { return }
        island?.lastInteraction = Date()
        Task {
            async let refreshProxy: Void = cliProxy.refreshIfConfigured(force: true)
            async let refreshLocal: Void = reloadReport(window: window, force: true)
            _ = await (refreshProxy, refreshLocal)
        }
    }

    func openUsageSettings() {
        island?.lastInteraction = Date()
        NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
    }

    /// Wraps one refresh control in a display-only one-second timeline only
    /// while a 429 cooldown is active. It flips `cooling` to false when
    /// `retryAfter` passes, re-enabling the control, and never starts a fetch.
    /// Keeping this around the control (not the page) leaves the quota and
    /// freshness countdowns untouched.
    struct CooldownClock<Content: View>: View {
        @Environment(\.snapshotNow) private var snapshotNow
        let retryAfter: Date?
        let content: (Bool, TimeInterval) -> Content

        init(retryAfter: Date?, @ViewBuilder content: @escaping (Bool, TimeInterval) -> Content) {
            self.retryAfter = retryAfter
            self.content = content
        }

        var body: some View {
            let initialNow = snapshotNow ?? Date()
            if let retryAfter, retryAfter > initialNow {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = snapshotNow ?? context.date
                    content(
                        now < retryAfter,
                        max(0, retryAfter.timeIntervalSince(now))
                    )
                }
            } else {
                content(false, 0)
            }
        }
    }

    // MARK: - Page body

    func contentBody(snapshot: CLIProxySnapshot?, cooling: Bool) -> some View {
        let providers = snapshot.map { Self.providerSummaries($0.accounts) } ?? []
        // Keep the owner's pick even if a refresh briefly hides that provider;
        // only the visible filter falls back to All while it is absent.
        let activeProvider = providers.contains(where: { $0.name == selectedProvider }) ? selectedProvider : nil

        return VStack(alignment: .leading, spacing: 8) {
            metaRow(snapshot: snapshot, providers: providers, activeProvider: activeProvider)

            if cliProxy.isLoading && cliProxy.totalFetchCount > 0 {
                liveProgressStrip
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    quotaContent(snapshot: snapshot, activeProvider: activeProvider, cooling: cooling)
                    thisMacCard(snapshot: snapshot)
                }
                .padding(.bottom, 10)
            }
            .bottomScrollFade(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Status & meta row

    func metaRow(
        snapshot: CLIProxySnapshot?,
        providers: [ProviderSummary],
        activeProvider: String?
    ) -> some View {
        HStack(spacing: 8) {
            freshnessLine(snapshot: snapshot)
                .layoutPriority(1)

            if providers.count > 1, let snapshot {
                providerFilter(providers, activeProvider: activeProvider, totalCount: snapshot.accounts.count)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 20 * DroppyUI.typeScale)
    }

    /// How old the cached limits are, amber after ten minutes. The minute tick
    /// is display-only, and the ticking text stays out of the accessibility
    /// tree so VoiceOver never re-announces it.
    @ViewBuilder
    func freshnessLine(snapshot: CLIProxySnapshot?) -> some View {
        HStack(spacing: 5) {
            if let snapshot {
                let fresh = Self.freshness(forAge: max(0, (snapshotNow ?? Date()).timeIntervalSince(snapshot.fetchedAt)))
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let now = snapshotNow ?? context.date
                    let current = Self.freshness(forAge: max(0, now.timeIntervalSince(snapshot.fetchedAt)))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(current.stale ? DroppyUI.amber : DroppyUI.mint.opacity(0.75))
                            .frame(width: 4.5, height: 4.5)
                        Text(current.label)
                            .foregroundStyle(current.stale ? DroppyUI.amber.opacity(0.95) : DroppyUI.textTertiary)
                            .lineLimit(1)
                    }
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(fresh.label))
                .help(fresh.label)
            } else if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
                Text(L10n.s("Updating live account quotas…"))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
            } else if cliProxy.errorMessage != nil {
                Text(L10n.s("Check that CLIProxyAPI is running, then retry."))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Circle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 4.5, height: 4.5)
                Text(cliProxy.hasKey ? L10n.s("Ready to refresh") : L10n.s("Not connected"))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
            }
        }
        .font(DroppyUI.captionFont(.medium))
    }

    var liveProgressStrip: some View {
        let total = max(1, cliProxy.totalFetchCount)
        let done = min(total, cliProxy.completedFetchCount)
        let fraction = Double(done) / Double(total)

        return HStack(spacing: 10) {
            Text(L10n.f("Fetching quotas · %lld of %lld", done, total))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            CleanProgressBar(fraction: fraction, tint: DroppyUI.Palette.usageSky, height: 3.5)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: fraction)
        }
        .padding(.horizontal, 10)
        .frame(height: 20 * DroppyUI.typeScale)
        .notchSurface(corner: 8)
    }

}

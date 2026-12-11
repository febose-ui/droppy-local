import SwiftUI

/// Lightweight in-memory TTL cache of local UsageReports per time window so
/// reopening the Usage tab or switching ranges never re-scans JSONL logs unnecessarily.
@MainActor
private enum IslandUsageReportCache {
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
    @ObservedObject private var cliProxy: CLIProxyStore
    var island: IslandState?
    @State private var window: UsageWindow = .today
    @State private var selectedProvider: String? = nil
    @State private var report: UsageReport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let previewMode: Bool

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

    private var page: some View {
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
    private var isQuotaCooldown: Bool { cliProxy.isQuotaRefreshCoolingDown }

    /// The subtitle carries the state that matters: connection, account
    /// count, or how many accounts are low. Freshness has its own line below.
    private func headerSubtitle(snapshot: CLIProxySnapshot?, lowCount: Int) -> String {
        guard cliProxy.hasKey else { return L10n.s("Not connected") }
        guard let snapshot else {
            if cliProxy.isLoading { return L10n.s("Syncing") }
            return cliProxy.errorMessage == nil ? L10n.s("Ready to refresh") : L10n.s("Failed")
        }
        let accounts = snapshot.accountCountLabel
        guard lowCount > 0 else { return accounts }
        return L10n.f("%@ · %@", accounts, L10n.f("%lld low", lowCount))
    }

    private func overallMood(snapshot: CLIProxySnapshot?, lowest: Int?) -> OrbMood {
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

    private var headerControls: some View {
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
    private func refreshLabel(cooling: Bool) -> some View {
        HStack(spacing: 4.5) {
            if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
            } else if cooling {
                Image(systemName: "clock.fill")
                    .font(.system(size: 9.5, weight: .semibold))
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9.5, weight: .semibold))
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

    private var refreshButtonTitle: String {
        if cliProxy.isLoading {
            if cliProxy.totalFetchCount > 0 {
                return L10n.f("%lld/%lld", cliProxy.completedFetchCount, cliProxy.totalFetchCount)
            }
            return L10n.s("Syncing")
        }
        return L10n.s("Refresh")
    }

    private func refreshAccessibilityValue(cooling: Bool) -> String {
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
            return Self.freshness(forAge: max(0, Date().timeIntervalSince(snapshot.fetchedAt))).label
        }
        return cliProxy.errorMessage ?? L10n.s("Ready to refresh")
    }

    private func triggerManualRefresh() {
        guard !previewMode, !cliProxy.isQuotaRefreshCoolingDown else { return }
        island?.lastInteraction = Date()
        Task {
            async let refreshProxy: Void = cliProxy.refreshIfConfigured(force: true)
            async let refreshLocal: Void = reloadReport(window: window, force: true)
            _ = await (refreshProxy, refreshLocal)
        }
    }

    private func openUsageSettings() {
        island?.lastInteraction = Date()
        NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
    }

    /// Wraps one refresh control in a display-only one-second timeline only
    /// while a 429 cooldown is active. It flips `cooling` to false when
    /// `retryAfter` passes, re-enabling the control, and never starts a fetch.
    /// Keeping this around the control (not the page) leaves the quota and
    /// freshness countdowns untouched.
    private struct CooldownClock<Content: View>: View {
        let retryAfter: Date?
        let content: (Bool, TimeInterval) -> Content

        init(retryAfter: Date?, @ViewBuilder content: @escaping (Bool, TimeInterval) -> Content) {
            self.retryAfter = retryAfter
            self.content = content
        }

        var body: some View {
            if let retryAfter, retryAfter > Date() {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    content(
                        context.date < retryAfter,
                        max(0, retryAfter.timeIntervalSince(context.date))
                    )
                }
            } else {
                content(false, 0)
            }
        }
    }

    // MARK: - Page body

    private func contentBody(snapshot: CLIProxySnapshot?, cooling: Bool) -> some View {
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

    private func metaRow(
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
    private func freshnessLine(snapshot: CLIProxySnapshot?) -> some View {
        HStack(spacing: 5) {
            if let snapshot {
                let fresh = Self.freshness(forAge: max(0, Date().timeIntervalSince(snapshot.fetchedAt)))
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let current = Self.freshness(forAge: max(0, context.date.timeIntervalSince(snapshot.fetchedAt)))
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

    private var liveProgressStrip: some View {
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

    // MARK: - Provider filter

    private struct ProviderSummary: Identifiable {
        let name: String
        let count: Int
        let lowestFraction: Double?
        var id: String { name }
    }

    private static func providerSummaries(_ accounts: [CLIProxyAccountLimit]) -> [ProviderSummary] {
        var grouped: [String: (count: Int, lowest: Double?)] = [:]
        for account in accounts {
            var entry = grouped[account.provider] ?? (0, nil)
            entry.count += 1
            for window in account.windows {
                if let current = entry.lowest {
                    if window.remainingFraction < current { entry.lowest = window.remainingFraction }
                } else {
                    entry.lowest = window.remainingFraction
                }
            }
            grouped[account.provider] = entry
        }
        return grouped.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in
                let entry = grouped[key]!
                return ProviderSummary(name: key, count: entry.count, lowestFraction: entry.lowest)
            }
    }

    private func providerFilter(
        _ providers: [ProviderSummary],
        activeProvider: String?,
        totalCount: Int
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                filterTab(
                    title: L10n.s("All"),
                    count: totalCount,
                    alertColor: nil,
                    isSelected: activeProvider == nil,
                    accessibilityValue: "\(totalCount)"
                ) {
                    island?.lastInteraction = Date()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { selectedProvider = nil }
                }

                ForEach(providers) { provider in
                    // Only show a status dot when a provider actually needs attention.
                    let alertColor: Color? = {
                        guard let low = provider.lowestFraction, low <= Self.lowQuotaThreshold else { return nil }
                        return quotaBarColor(remainingFraction: low)
                    }()
                    filterTab(
                        title: provider.name,
                        count: provider.count > 1 ? provider.count : nil,
                        alertColor: alertColor,
                        isSelected: activeProvider == provider.name,
                        accessibilityValue: "\(provider.count)"
                    ) {
                        island?.lastInteraction = Date()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                            selectedProvider = activeProvider == provider.name ? nil : provider.name
                        }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.vertical, 1)

            // Keep every provider reachable when scaled labels outgrow the row.
            Menu {
                Picker(L10n.s("Provider"), selection: Binding(
                    get: { activeProvider },
                    set: { value in
                        island?.lastInteraction = Date()
                        selectedProvider = value
                    }
                )) {
                    Text(L10n.f("%@ · %@", L10n.s("All"), "\(totalCount)")).tag(String?.none)
                    ForEach(providers) { provider in
                        Text(L10n.f("%@ · %@", provider.name, "\(provider.count)")).tag(Optional(provider.name))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Text(activeProvider ?? L10n.s("All")).lineLimit(1)
                    Image(systemName: "chevron.down")
                }
                .font(DroppyUI.bodyFont(.medium))
                .padding(.horizontal, 9)
                .frame(minHeight: 18 * DroppyUI.typeScale)
                .background(Color.white.opacity(0.13), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(L10n.s("Provider"))
            .accessibilityValue(Text(activeProvider ?? L10n.s("All")))
        }
        .frame(height: 20 * DroppyUI.typeScale)
    }

    private func filterTab(
        title: String,
        count: Int?,
        alertColor: Color?,
        isSelected: Bool,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let alertColor {
                    Circle().fill(alertColor).frame(width: 4.5, height: 4.5)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(DroppyUI.bodyFont(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : DroppyUI.textSecondary)
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(DroppyUI.number(9.5, .medium))
                        .foregroundStyle(isSelected ? .white.opacity(0.72) : DroppyUI.textTertiary)
                }
            }
            .padding(.horizontal, 7.5)
            .frame(height: 18 * DroppyUI.typeScale)
            .background(isSelected ? Color.white.opacity(0.13) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Quota content

    @ViewBuilder
    private func quotaContent(
        snapshot: CLIProxySnapshot?,
        activeProvider: String?,
        cooling: Bool
    ) -> some View {
        if !cliProxy.hasKey {
            connectCard
        } else {
            if cooling {
                cooldownBanner
            } else if let error = cliProxy.errorMessage {
                errorBanner(error)
            }

            if let snap = snapshot {
                let groups = Self.groupedAccounts(snap.accounts, filter: activeProvider)
                if groups.isEmpty {
                    if snap.accounts.isEmpty {
                        emptyAccountsCard
                    } else {
                        emptyFilterCard(activeProvider: activeProvider)
                    }
                } else {
                    ForEach(groups) { group in
                        quotaGroup(group, referenceDate: snap.fetchedAt, cooling: cooling)
                    }
                }
            } else if cliProxy.isLoading {
                loadingPlaceholders
            } else if cliProxy.errorMessage == nil && !cooling {
                readyToRefreshCard
            }
        }
    }

    // MARK: - Connect / ready / cooldown / error

    private var providerTiles: some View {
        HStack(spacing: -6) {
            AgentToolTile(tool: "claude", size: 22)
            AgentToolTile(tool: "codex", size: 22)
            AgentToolTile(tool: "antigravity", size: 22)
        }
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                providerTiles
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Connect CLIProxyAPI"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("Connect CLIProxyAPI to see remaining quotas for all your accounts."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button {
                    openUsageSettings()
                } label: {
                    capsuleLabel(L10n.s("Connect…"), icon: "link")
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Open Usage in Settings"))
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private var readyToRefreshCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                providerTiles
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Quotas haven’t been fetched yet. Use Refresh quotas when you want them."))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Live quotas from your local CLIProxyAPI accounts."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                CooldownClock(retryAfter: cliProxy.retryAfter) { cooling, _ in
                    Button {
                        triggerManualRefresh()
                    } label: {
                        capsuleLabel(L10n.s("Refresh quotas"), icon: "arrow.clockwise")
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(previewMode || cooling)
                    .opacity(cooling ? 0.5 : 1)
                    .accessibilityHint(Text(L10n.s("Fetches account quotas from CLIProxyAPI now.")))
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private var cooldownBanner: some View {
        let retryAfter = cliProxy.retryAfter
        let staticLabel: String = {
            guard let retryAfter else { return L10n.s("Cooling down") }
            return L10n.f(
                "%@ · %@",
                L10n.s("Cooling down"),
                CLIProxyError.retryAfterLabel(max(0, retryAfter.timeIntervalSinceNow))
            )
        }()

        return CooldownClock(retryAfter: retryAfter) { cooling, remaining in
            HStack(spacing: 8) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(cooling ? L10n.s("Cooling down") : L10n.s("Ready to refresh"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(cooling ? DroppyUI.amber : DroppyUI.textSecondary)
                    if cooling {
                        Text(L10n.f(
                            "%@ · %@",
                            L10n.s("Retry"),
                            CLIProxyError.retryAfterLabel(remaining)
                        ))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                    } else if let error = cliProxy.errorMessage {
                        Text(error)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(2)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(cooling ? staticLabel : L10n.s("Ready to refresh")))

                Spacer(minLength: 4)

                if !cooling {
                    Button(L10n.s("Retry")) {
                        triggerManualRefresh()
                    }
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .disabled(previewMode)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rSmall)
        }
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DroppyUI.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(error)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if cliProxy.snapshot != nil {
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.amber.opacity(0.78))
                }
            }
            Spacer(minLength: 4)
            Button(L10n.s("Retry")) {
                triggerManualRefresh()
            }
            .buttonStyle(DroppyPressStyle())
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.amber)
            .disabled(previewMode)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rSmall)
        .help(error)
    }

    private var emptyAccountsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.s("Add an account in CLIProxyAPI, then refresh quotas."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 4)
                CooldownClock(retryAfter: cliProxy.retryAfter) { cooling, _ in
                    Button {
                        triggerManualRefresh()
                    } label: {
                        capsuleLabel(L10n.s("Refresh quotas"), icon: "arrow.clockwise")
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(previewMode || cooling)
                    .opacity(cooling ? 0.5 : 1)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private func emptyFilterCard(activeProvider: String?) -> some View {
        HStack(spacing: 8) {
            Text(activeProvider ?? "")
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            Text(L10n.s("Empty"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
            Spacer(minLength: 4)
            Button(L10n.s("Show all")) {
                island?.lastInteraction = Date()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { selectedProvider = nil }
            }
            .buttonStyle(DroppyPressStyle())
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.accent)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private func capsuleLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(title)
                .lineLimit(1)
        }
        .font(DroppyUI.bodyFont(.semibold))
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 11)
        .frame(height: 24)
        .background(Color.white.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
    }

    private var loadingPlaceholders: some View {
        VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.white.opacity(0.10))
                                .frame(width: index == 0 ? 120 : 96, height: 9)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.white.opacity(0.05))
                                .frame(width: 68, height: 7)
                        }
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                            .frame(height: 30)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                            .frame(height: 30)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface(corner: 12)
            }
        }
    }

    // MARK: - Grouped accounts

    private struct QuotaGroup: Identifiable {
        let provider: String
        let accounts: [CLIProxyAccountLimit]
        let worstFraction: Double?
        var id: String { provider }
    }

    private static func worstFraction(in account: CLIProxyAccountLimit) -> Double? {
        account.windows.map(\.remainingFraction).min()
    }

    /// Provider groups, the neediest first. Disabled accounts don't drag a
    /// group's headline down while a live account still has something to say.
    private static func groupWorst(_ accounts: [CLIProxyAccountLimit]) -> Double? {
        let live = accounts.filter { $0.status != .disabled }
        let pool = live.isEmpty ? accounts : live
        return pool.compactMap { worstFraction(in: $0) }.min()
    }

    private static func groupedAccounts(
        _ accounts: [CLIProxyAccountLimit],
        filter: String?
    ) -> [QuotaGroup] {
        let filtered = filter.map { name in accounts.filter { $0.provider == name } } ?? accounts
        let grouped = Dictionary(grouping: filtered, by: \.provider)
        return grouped.map { provider, list in
            QuotaGroup(
                provider: provider,
                accounts: list.sorted(by: accountOrder),
                worstFraction: groupWorst(list)
            )
        }
        .sorted { lhs, rhs in
            let left = lhs.worstFraction ?? .infinity
            let right = rhs.worstFraction ?? .infinity
            if left != right { return left < right }
            return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
        }
    }

    /// Lowest remaining first, disabled accounts last, then by name.
    private static func accountOrder(_ lhs: CLIProxyAccountLimit, _ rhs: CLIProxyAccountLimit) -> Bool {
        let leftDisabled = lhs.status == .disabled
        let rightDisabled = rhs.status == .disabled
        if leftDisabled != rightDisabled { return !leftDisabled }
        let left = worstFraction(in: lhs) ?? .infinity
        let right = worstFraction(in: rhs) ?? .infinity
        if left != right { return left < right }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    private func quotaGroup(_ group: QuotaGroup, referenceDate: Date, cooling: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            groupHeader(group)
            ForEach(group.accounts) { account in
                accountCard(
                    account,
                    referenceDate: referenceDate,
                    isUpdating: cliProxy.loadingAccountIDs.contains(account.id),
                    cooling: cooling
                )
            }
        }
    }

    private func groupHeader(_ group: QuotaGroup) -> some View {
        let worst = group.worstFraction.map { Int((max(0, min(1, $0)) * 100).rounded()) }
        return HStack(spacing: 6) {
            Circle()
                .fill(Self.providerAccent(group.provider))
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(group.provider)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
            Text("\(group.accounts.count)")
                .font(DroppyUI.number(9.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .padding(.horizontal, 4.5)
                .frame(minHeight: 14 * DroppyUI.typeScale)
                .background(Color.white.opacity(0.06), in: Capsule())
            Spacer(minLength: 4)
            if let worst {
                Text(L10n.f("%lld%%", worst))
                    .font(DroppyUI.number(9.5, .semibold))
                    .foregroundStyle(quotaBarColor(remainingFraction: group.worstFraction ?? 0))
            }
        }
        .frame(minHeight: 16 * DroppyUI.typeScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(group.provider))
        .accessibilityValue(Text(worst.map { "\(group.accounts.count) · \($0)%" } ?? "\(group.accounts.count)"))
    }

    // MARK: - Account card

    private func accountCard(
        _ account: CLIProxyAccountLimit,
        referenceDate: Date,
        isUpdating: Bool,
        cooling: Bool
    ) -> some View {
        let handle = Self.splitHandle(account.displayNameForDisplay)
        // Low quota is encoded on the percentage and the bar; only a status
        // problem tints the whole card.
        let cardTint = cardTint(for: account)

        return VStack(alignment: .leading, spacing: 7) {
            identityRow(account, handle: handle, isUpdating: isUpdating)

            if !account.windows.isEmpty {
                windowsBlock(account, referenceDate: referenceDate)
                let note = statusNote(for: account)
                if let note {
                    statusNoteRow(note.text, tint: note.tint)
                }
                if let error = trimmed(account.quotaError), error != note?.text {
                    quotaErrorRow(error, cooling: cooling)
                }
            } else if isUpdating {
                loadingQuotaRow
            } else if let error = trimmed(account.quotaError) {
                quotaErrorRow(error, cooling: cooling)
            } else if account.status == .active || isCoolingDown(account.status) {
                emptyWindowsRow(for: account, cooling: cooling)
            } else if let note = statusNote(for: account) {
                statusNoteRow(note.text, tint: note.tint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: cardTint, highlighted: cardTint != nil, corner: 12)
    }

    private func identityRow(
        _ account: CLIProxyAccountLimit,
        handle: (primary: String, domain: String?),
        isUpdating: Bool
    ) -> some View {
        HStack(spacing: 8) {
            AgentToolTile(tool: account.provider, size: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(handle.primary)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    if let domain = handle.domain {
                        Text(domain)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)

                if let plan = account.plan, !plan.isEmpty {
                    planChip(plan, accent: Self.providerAccent(account.provider))
                }
            }

            Spacer(minLength: 5)

            trailingAccountStatus(account: account, isUpdating: isUpdating)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.identityAccessibilityLabel(account, isUpdating: isUpdating)))
        .help(account.displayNameForDisplay)
    }

    /// One spoken identity per card: the tile is decorative, so the provider
    /// is named here, followed by the handle, plan and state.
    private static func identityAccessibilityLabel(
        _ account: CLIProxyAccountLimit,
        isUpdating: Bool
    ) -> String {
        var parts = [account.provider, account.displayNameForDisplay]
        if let plan = account.plan, !plan.isEmpty {
            parts.append(planLabel(plan))
        }
        if isUpdating {
            parts.append(L10n.s("Syncing"))
        } else {
            switch account.status {
            case .active:
                if account.windows.isEmpty { parts.append(L10n.s("Connected")) }
            case .coolingDown:
                parts.append(L10n.s("Cooling down"))
            case .disabled:
                parts.append(L10n.s("Disabled"))
            case .unavailable:
                parts.append(L10n.s("Unavailable"))
            }
        }
        return parts.joined(separator: " · ")
    }

    private func planChip(_ plan: String, accent: Color) -> some View {
        Text(Self.planLabel(plan).uppercased())
            .font(NotchType.caps(9.5))
            .tracking(0.5)
            .foregroundStyle(accent)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(accent.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(accent.opacity(0.2), lineWidth: 0.5))
    }

    @ViewBuilder
    private func trailingAccountStatus(account: CLIProxyAccountLimit, isUpdating: Bool) -> some View {
        if isUpdating {
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel(Text(L10n.s("Syncing")))
        } else {
            switch account.status {
            case .active:
                if account.windows.isEmpty {
                    Text(L10n.s("Connected"))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            case .coolingDown:
                statusBadge(L10n.s("Cooling down"), tint: DroppyUI.amber)
            case .disabled:
                statusBadge(L10n.s("Disabled"), tint: DroppyUI.textSecondary)
            case .unavailable:
                statusBadge(L10n.s("Unavailable"), tint: DroppyUI.test)
            }
        }
    }

    private func statusBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }

    // MARK: - Windows

    private enum CountdownStyle {
        case prominent, compact
    }

    /// Worst window first; equal fractions keep the provider's own order.
    private static func orderedWindows(_ windows: [CLIProxyLimitWindow]) -> [CLIProxyLimitWindow] {
        windows.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.remainingFraction != rhs.element.remainingFraction {
                    return lhs.element.remainingFraction < rhs.element.remainingFraction
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    @ViewBuilder
    private func windowsBlock(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        let ordered = Self.orderedWindows(account.windows)
        let worst = ordered.first
        let rest = Array(ordered.dropFirst())
        let labelNow = Date()
        let needsClock = account.windows.contains { $0.resetAt != nil || $0.remainingSeconds != nil }

        if needsClock {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                windowStack(
                    worst: worst,
                    rest: rest,
                    account: account,
                    referenceDate: referenceDate,
                    now: context.date,
                    labelNow: labelNow
                )
            }
        } else {
            windowStack(
                worst: worst,
                rest: rest,
                account: account,
                referenceDate: referenceDate,
                now: labelNow,
                labelNow: labelNow
            )
        }
    }

    private func windowStack(
        worst: CLIProxyLimitWindow?,
        rest: [CLIProxyLimitWindow],
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let worst {
                worstWindowRow(
                    worst,
                    account: account,
                    referenceDate: referenceDate,
                    now: now,
                    labelNow: labelNow
                )
            }
            if !rest.isEmpty {
                if worst != nil {
                    NotchHairline()
                        .padding(.vertical, 1)
                }
                VStack(spacing: 4) {
                    ForEach(rest) { win in
                        compactWindowRow(
                            win,
                            account: account,
                            referenceDate: referenceDate,
                            now: now,
                            labelNow: labelNow
                        )
                    }
                }
            }
        }
    }

    private func worstWindowRow(
        _ win: CLIProxyLimitWindow,
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        let level = Self.quotaLevel(win.remainingFraction)
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let numberColor = quotaNumberColor(remainingFraction: win.remainingFraction)
        let title = shortWindowTitle(win.label)

        return HStack(alignment: .center, spacing: 9) {
            Text("\(win.remainingPercent)%")
                .font(DroppyUI.number(20, .semibold))
                .foregroundStyle(numberColor)
                .frame(minWidth: 46, alignment: .leading)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(level == .normal ? DroppyUI.textSecondary : numberColor.opacity(0.9))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    resetCountdown(win, referenceDate: referenceDate, now: now, style: .prominent)
                }
                CleanProgressBar(fraction: win.remainingFraction, tint: barColor, height: 5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: win.remainingFraction)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.quotaAccessibilityLabel(
            provider: account.provider,
            account: account.displayNameForDisplay,
            window: title,
            percent: win.remainingPercent,
            level: level,
            reset: Self.resetPhrase(for: win, now: labelNow, referenceDate: referenceDate)
        )))
    }

    private func compactWindowRow(
        _ win: CLIProxyLimitWindow,
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        let level = Self.quotaLevel(win.remainingFraction)
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let numberColor = quotaNumberColor(remainingFraction: win.remainingFraction)
        let title = shortWindowTitle(win.label)

        return HStack(spacing: 7) {
            Text(title)
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(level == .normal ? DroppyUI.textSecondary : numberColor.opacity(0.9))
                .lineLimit(1)
                .frame(minWidth: 52, alignment: .leading)

            CleanProgressBar(fraction: win.remainingFraction, tint: barColor, height: 3.5)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: win.remainingFraction)

            Text("\(win.remainingPercent)%")
                .font(DroppyUI.number(10.5, .medium))
                .foregroundStyle(numberColor)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 30 * DroppyUI.typeScale, alignment: .trailing)
                .lineLimit(1)

            resetCountdown(win, referenceDate: referenceDate, now: now, style: .compact)
                .frame(minWidth: 38, alignment: .trailing)
        }
        .frame(minHeight: 14 * DroppyUI.typeScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.quotaAccessibilityLabel(
            provider: account.provider,
            account: account.displayNameForDisplay,
            window: title,
            percent: win.remainingPercent,
            level: level,
            reset: Self.resetPhrase(for: win, now: labelNow, referenceDate: referenceDate)
        )))
    }

    /// The countdown alone ticks, once a minute, from the local clock. The
    /// percentage and bars stay put until the next manual refresh, and the
    /// ticking text is hidden from accessibility so it is never announced.
    @ViewBuilder
    private func resetCountdown(
        _ win: CLIProxyLimitWindow,
        referenceDate: Date,
        now: Date,
        style: CountdownStyle
    ) -> some View {
        switch Self.resetState(for: win, now: now, referenceDate: referenceDate) {
        case .none:
            EmptyView()
        case .resetting:
            Text(L10n.s("Resetting"))
                .font(DroppyUI.number(style == .prominent ? 10 : 9.5, .medium))
                .foregroundStyle(DroppyUI.amber)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        case .counting(let seconds):
            Text(style == .prominent
                 ? L10n.f("Resets in %@", Self.compactDuration(seconds))
                 : Self.compactDuration(seconds))
                .font(DroppyUI.number(style == .prominent ? 10 : 9.5, .regular))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private var loadingQuotaRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(L10n.s("Loading quota…"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func emptyWindowsRow(for account: CLIProxyAccountLimit, cooling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.s("No quota windows reported for this account."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !cooling {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.captionFont(.medium))
                }
                .foregroundStyle(isCoolingDown(account.status) ? DroppyUI.amber.opacity(0.9) : DroppyUI.amber.opacity(0.78))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func quotaErrorRow(_ message: String, cooling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(DroppyUI.test)
                    .accessibilityHidden(true)
                Text(message)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(DroppyUI.test.opacity(0.92))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !cooling {
                Text(L10n.s("Refresh to update"))
                    .font(DroppyUI.captionFont(.medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .padding(.leading, 14.5)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.test.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(message)
    }

    private func statusNote(for account: CLIProxyAccountLimit) -> (text: String, tint: Color)? {
        switch account.status {
        case .coolingDown(let detail):
            return (
                trimmed(detail) ?? L10n.s("This account is cooling down before its quota resets."),
                DroppyUI.amber
            )
        case .unavailable(let detail):
            return (
                trimmed(detail) ?? L10n.s("CLIProxyAPI can’t use this account right now."),
                DroppyUI.test
            )
        case .disabled:
            return (L10n.s("This account is disabled in CLIProxyAPI."), DroppyUI.textSecondary)
        case .active:
            return nil
        }
    }

    private func statusNoteRow(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(tint.opacity(0.9))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(text)
    }

    // MARK: - This Mac (local report)

    private func thisMacCard(snapshot: CLIProxySnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .accessibilityHidden(true)
                Text(L10n.s("This Mac"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 4)
                windowPills
            }

            HStack(alignment: .top, spacing: 8) {
                metric(
                    value: report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total),
                    caption: L10n.s("Tokens")
                )
                metric(value: "\(report.summary.sessions)", caption: L10n.s("Sessions"))
                metric(
                    value: UsageFormatting.minutes(report.summary.agentMinutes),
                    caption: L10n.s("Agent time")
                )
                if let requests = snapshot?.proxyRequests, requests > 0 {
                    metric(value: "\(requests)", caption: L10n.s("req"))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private func metric(value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(DroppyUI.number(13, .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            CapsText(caption, tint: DroppyUI.textTertiary, size: 9.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The local report's range. It only reloads local usage; quotas are never
    /// touched by this control.
    private var windowPills: some View {
        HStack(spacing: 1) {
            ForEach(UsageWindow.allCases) { option in
                let isSelected = window == option
                Button {
                    island?.lastInteraction = Date()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        window = option
                    }
                } label: {
                    Text(shortWindowLabel(option))
                        .font(DroppyUI.captionFont(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : DroppyUI.textTertiary)
                        .padding(.horizontal, 5.5)
                        .frame(height: 17)
                        .background(isSelected ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.s(option.rawValue)))
                .accessibilityHint(Text(L10n.s("Reloads local usage from this Mac. Quotas stay as they are.")))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
            }
        }
    }

    // MARK: - Shared helpers

    static func splitHandle(_ raw: String) -> (primary: String, domain: String?) {
        guard let at = raw.firstIndex(of: "@"), at > raw.startIndex else {
            return (raw, nil)
        }
        return (String(raw[..<at]), String(raw[at...]))
    }

    private func trimmed(_ message: String?) -> String? {
        guard let value = message?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private func cardTint(for account: CLIProxyAccountLimit) -> Color? {
        switch account.status {
        case .unavailable:
            return DroppyUI.test
        case .coolingDown:
            return DroppyUI.amber
        case .disabled, .active:
            return nil
        }
    }

    private func isCoolingDown(_ status: CLIProxyAccountStatus) -> Bool {
        if case .coolingDown = status { return true }
        return false
    }

    private func shortWindowTitle(_ raw: String) -> String {
        switch raw {
        case "5h session", "5h limit": return L10n.s("5h limit")
        case "7d weekly", "7d limit": return L10n.s("7d limit")
        case "Gemini Flash": return "Flash"
        default: return raw
        }
    }

    private static func planLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: " ")
        guard !trimmed.isEmpty else { return trimmed }
        guard trimmed == trimmed.lowercased() else { return trimmed }
        return trimmed.prefix(1).uppercased() + String(trimmed.dropFirst())
    }

    static func providerAccent(_ provider: String) -> Color {
        switch provider.lowercased() {
        case let p where p.contains("claude"): DroppyUI.Palette.providerClaude
        case let p where p.contains("codex") || p.contains("openai"): DroppyUI.Palette.providerCodex
        case let p where p.contains("antigravity"): DroppyUI.Palette.usageSky
        case let p where p.contains("gemini"): DroppyUI.Palette.screenshotBlue
        case let p where p.contains("devin"): DroppyUI.Palette.providerDevin
        default: DroppyUI.Palette.integrationLavender
        }
    }

    static func sortedAccounts(_ accounts: [CLIProxyAccountLimit]) -> [CLIProxyAccountLimit] {
        accounts.sorted { lhs, rhs in
            let lHas = !lhs.windows.isEmpty
            let rHas = !rhs.windows.isEmpty
            if lHas != rHas { return lHas && !rHas }
            let lActive = lhs.status == .active
            let rActive = rhs.status == .active
            if lActive != rActive { return lActive && !rActive }
            if lhs.provider != rhs.provider {
                return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    // MARK: - Freshness

    private struct Freshness {
        let label: String
        let stale: Bool
    }

    /// "Synced 2m ago", "Stale · 2h ago" past ten minutes. Pure display math —
    /// nothing here asks CLIProxyAPI for anything.
    private static func freshness(forAge age: TimeInterval) -> Freshness {
        let stale = age >= 10 * 60
        let relative: String
        if age < 60 {
            relative = L10n.s("just now")
        } else if age < 3_600 {
            relative = L10n.f("%@ ago", L10n.f("%lldm", max(1, Int(age / 60))))
        } else if age < 86_400 {
            relative = L10n.f("%@ ago", L10n.f("%lldh", max(1, Int(age / 3_600))))
        } else {
            relative = L10n.f("%@ ago", L10n.f("%lldd", max(1, Int(age / 86_400))))
        }
        return Freshness(
            label: stale ? L10n.f("Stale · %@", relative) : L10n.f("Synced %@", relative),
            stale: stale
        )
    }

    // MARK: - Quota maths and colours

    private static let lowQuotaThreshold: Double = 0.25
    private static let criticalQuotaThreshold: Double = 0.15

    /// Accounts (not windows) that need attention. Disabled accounts are left
    /// out: their old windows are history, not a live warning.
    private static func lowQuotaCount(_ accounts: [CLIProxyAccountLimit]) -> Int {
        accounts.reduce(0) { count, account in
            guard account.status != .disabled else { return count }
            let isLow = account.windows.contains { $0.remainingFraction <= lowQuotaThreshold }
            return count + (isLow ? 1 : 0)
        }
    }

    /// The lowest live percentage, ignoring disabled accounts so the header orb
    /// does not stay red for an account that is switched off.
    private static func lowestRemainingPercent(_ accounts: [CLIProxyAccountLimit]) -> Int? {
        var lowest: Int?
        for account in accounts where account.status != .disabled {
            for window in account.windows {
                let percent = window.remainingPercent
                lowest = min(lowest ?? percent, percent)
            }
        }
        return lowest
    }

    private enum QuotaLevel {
        case normal, low, critical
    }

    private static func quotaLevel(_ fraction: Double) -> QuotaLevel {
        if fraction <= criticalQuotaThreshold { return .critical }
        if fraction <= lowQuotaThreshold { return .low }
        return .normal
    }

    private func quotaBarColor(remainingFraction: Double) -> Color {
        if remainingFraction > Self.lowQuotaThreshold { return DroppyUI.mint }
        if remainingFraction > Self.criticalQuotaThreshold { return DroppyUI.amber }
        return DroppyUI.test
    }

    private func quotaNumberColor(remainingFraction: Double) -> Color {
        if remainingFraction <= Self.criticalQuotaThreshold { return DroppyUI.test }
        if remainingFraction <= Self.lowQuotaThreshold { return DroppyUI.amber }
        return .white.opacity(0.95)
    }

    // MARK: - Reset countdowns

    private enum ResetState {
        case none
        case counting(TimeInterval)
        case resetting
    }

    /// Live reset time: `resetAt` when known, otherwise the fetched
    /// `remainingSeconds` carried forward from the snapshot's date. A reset that
    /// has already happened reads "Resetting", never "<1m".
    private static func resetState(
        for win: CLIProxyLimitWindow,
        now: Date,
        referenceDate: Date
    ) -> ResetState {
        let remaining: TimeInterval?
        if let resetAt = win.resetAt {
            remaining = resetAt.timeIntervalSince(now)
        } else if let seconds = win.remainingSeconds {
            remaining = seconds - now.timeIntervalSince(referenceDate)
        } else {
            remaining = nil
        }
        guard let remaining else { return .none }
        return remaining > 0 ? .counting(remaining) : .resetting
    }

    private static func resetPhrase(
        for win: CLIProxyLimitWindow,
        now: Date,
        referenceDate: Date
    ) -> String? {
        switch resetState(for: win, now: now, referenceDate: referenceDate) {
        case .none:
            return nil
        case .resetting:
            return L10n.s("Resetting")
        case .counting(let seconds):
            return L10n.f("Resets in %@", compactDuration(seconds))
        }
    }

    /// "2h 5m", "3d", "45m". Minutes round up so a countdown never shows "<1m".
    private static func compactDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int((seconds / 60).rounded(.up)))
        let days = totalMinutes / 1_440
        let hours = (totalMinutes % 1_440) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            let dayText = L10n.f("%lldd", days)
            return hours > 0 ? L10n.f("%@ %@", dayText, L10n.f("%lldh", hours)) : dayText
        }
        if hours > 0 {
            let hourText = L10n.f("%lldh", hours)
            return mins > 0 ? L10n.f("%@ %@", hourText, L10n.f("%lldm", mins)) : hourText
        }
        return L10n.f("%lldm", mins)
    }

    private static func quotaAccessibilityLabel(
        provider: String,
        account: String,
        window: String,
        percent: Int,
        level: QuotaLevel,
        reset: String?
    ) -> String {
        var parts = [provider, account, window, L10n.f("%lld%%", percent)]
        if level != .normal { parts.append(L10n.s("Low")) }
        if let reset { parts.append(reset) }
        return parts.joined(separator: " · ")
    }

    private func shortWindowLabel(_ w: UsageWindow) -> String {
        switch w {
        case .today: L10n.s("1d")
        case .sevenDays: L10n.s("7d")
        case .thirtyDays: L10n.s("30d")
        case .all: L10n.s("All")
        }
    }

    // MARK: - Local report

    @MainActor
    private func reloadReport(window target: UsageWindow, force: Bool) async {
        if !force, let fresh = IslandUsageReportCache.freshReport(for: target) {
            report = fresh
            return
        }
        if let cached = IslandUsageReportCache.entries[target]?.report {
            report = cached
        }
        let fresh = await UsageReader.shared.report(window: target)
        guard !Task.isCancelled, target == window else { return }
        IslandUsageReportCache.store(fresh, for: target)
        report = fresh
    }
}

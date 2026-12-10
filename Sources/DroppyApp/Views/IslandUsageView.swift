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

/// Calm, high-contrast CLIProxyAPI account quota view and local usage summary.
/// CLIProxyAPI requests run strictly when the user clicks Refresh: opening the
/// page only re-reads the Keychain flag and the cached snapshot, and the local
/// report is rebuilt from disk. Cached limits stay on screen even when a fetch
/// fails, with a freshness line saying how old they are.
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
            .onAppear {
                guard !previewMode else { return }
                // Check Keychain status only — never auto-fetches CLIProxyAPI on open.
                cliProxy.syncKeyStatus()
            }
            .task(id: window) {
                guard !previewMode else { return }
                await reloadReport(window: window, force: false)
            }
    }

    private var page: some View {
        let snapshot = cliProxy.snapshot
        let lowest = Self.lowestRemainingPercent(snapshot?.accounts ?? [])
        let lowCount = Self.lowQuotaCount(snapshot?.accounts ?? [])
        let cooling = isQuotaCooldown

        return IslandPageTemplate(
            icon: NotchHUDView.Tab.usage.icon,
            iconTint: NotchHUDView.Tab.usage.tint,
            title: L10n.s("Usage"),
            subtitle: "",
            trailingHeader: { headerControls },
            card: { contentBody(snapshot: snapshot, cooling: cooling) }
        )
        .orb(overallMood(snapshot: snapshot, lowest: lowest))
        .tag(
            lowCount > 0 ? L10n.f("%lld low", lowCount) : nil,
            tint: (lowest ?? 100) <= 15 ? DroppyUI.test : DroppyUI.amber
        )
    }

    /// Wraps one refresh control in a display-only one-second timeline only
    /// while a 429 cooldown is active. It flips `cooling` to false when
    /// `retryAfter` passes, re-enabling the control, and never starts a fetch.
    /// Keeping this around the control (not the page) leaves the quota and
    /// freshness countdown timelines untouched.
    private struct CooldownGate<Content: View>: View {
        let retryAfter: Date?
        let content: (Bool) -> Content

        init(retryAfter: Date?, @ViewBuilder content: @escaping (Bool) -> Content) {
            self.retryAfter = retryAfter
            self.content = content
        }

        var body: some View {
            if let retryAfter, retryAfter > Date() {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    content(context.date < retryAfter)
                }
            } else {
                content(false)
            }
        }
    }

    // MARK: - Header

    /// A local 429 cooldown disables every quota-refresh control on the page.
    private var isQuotaCooldown: Bool { cliProxy.isQuotaRefreshCoolingDown }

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
                island?.lastInteraction = Date()
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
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
            CooldownGate(retryAfter: cliProxy.retryAfter) { cooling in
                Button {
                    triggerManualRefresh()
                } label: {
                    HStack(spacing: 4.5) {
                        if cliProxy.isLoading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        Text(refreshButtonTitle)
                            .font(DroppyUI.font(10.5, .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(cliProxy.isLoading ? 0.72 : 0.92))
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Color.white.opacity(0.09), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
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
        return L10n.s("Ready to refresh")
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

    // MARK: - Body

    private func contentBody(snapshot: CLIProxySnapshot?, cooling: Bool) -> some View {
        let providers = snapshot.map { Self.providerSummaries($0.accounts) } ?? []
        // Keep the user's pick even if a refresh briefly hides that provider;
        // only the visible tab falls back to All while it is absent.
        let activeProvider = providers.contains(where: { $0.name == selectedProvider }) ? selectedProvider : nil
        let showsFreshness = cliProxy.hasKey
            && (snapshot != nil || cliProxy.isLoading || cliProxy.errorMessage == nil)

        return VStack(alignment: .leading, spacing: 8) {
            summaryStrip(snapshot: snapshot)

            if showsFreshness {
                freshnessRow(snapshot: snapshot, cooling: cooling)
            }

            if cliProxy.isLoading && cliProxy.totalFetchCount > 0 {
                liveProgressStrip
            }

            if providers.count > 1, let snapshot {
                providerFilterBar(providers, activeProvider: activeProvider, totalCount: snapshot.accounts.count)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    limitsSection(snapshot: snapshot, activeProvider: activeProvider, cooling: cooling)
                }
                .padding(.bottom, 10)
            }
            .bottomScrollFade(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Quiet Summary Strip

    private func summaryStrip(snapshot: CLIProxySnapshot?) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total))
                    .font(DroppyUI.number(11.5, .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                + Text(" \(L10n.s("tok"))")
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textTertiary)

                Text("·")
                    .foregroundStyle(DroppyUI.textTertiary.opacity(0.6))

                Text("\(report.summary.sessions)")
                    .font(DroppyUI.number(11, .medium))
                    .foregroundStyle(.white.opacity(0.84))
                + Text(" \(L10n.s("sess"))")
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textTertiary)

                Text("·")
                    .foregroundStyle(DroppyUI.textTertiary.opacity(0.6))

                Text(L10n.f("%lldm", Int(report.summary.agentMinutes.rounded())))
                    .font(DroppyUI.number(11, .medium))
                    .foregroundStyle(DroppyUI.textSecondary)

                if let reqs = snapshot?.proxyRequests, reqs > 0 {
                    Text("·")
                        .foregroundStyle(DroppyUI.textTertiary.opacity(0.6))
                    Text("\(reqs) \(L10n.s("req"))")
                        .font(DroppyUI.number(10.5, .medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 4)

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
                            .font(DroppyUI.font(9.5, isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.white : DroppyUI.textTertiary)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(
                                isSelected ? Color.white.opacity(0.12) : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .notchSurface(corner: DroppyUI.rSmall)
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

    /// One thin line under the summary: how old the cached limits are, turning
    /// amber after ten minutes with a plain "Refresh to update" hint. The tick is
    /// display-only; stale data is never fetched automatically.
    @ViewBuilder
    private func freshnessRow(snapshot: CLIProxySnapshot?, cooling: Bool) -> some View {
        HStack(spacing: 5) {
            if let snapshot {
                // The label is read from the snapshot once; the visible text
                // ticks without touching the accessibility tree each minute.
                let fresh = Self.freshness(forAge: max(0, Date().timeIntervalSince(snapshot.fetchedAt)))
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let age = max(0, context.date.timeIntervalSince(snapshot.fetchedAt))
                    let current = Self.freshness(forAge: age)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(current.stale ? DroppyUI.amber : DroppyUI.mint.opacity(0.75))
                            .frame(width: 4.5, height: 4.5)
                        Text(current.label)
                            .foregroundStyle(current.stale ? DroppyUI.amber.opacity(0.95) : DroppyUI.textTertiary)
                        if current.stale, !cooling {
                            Text("·")
                                .foregroundStyle(DroppyUI.textTertiary.opacity(0.55))
                            Text(L10n.s("Refresh to update"))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(
                    fresh.stale && !cooling
                        ? L10n.f("%@ · %@", fresh.label, L10n.s("Refresh to update"))
                        : fresh.label
                ))
            } else if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
                Text(L10n.s("Updating live account quotas…"))
                    .foregroundStyle(DroppyUI.textSecondary)
            } else if cliProxy.hasKey {
                Circle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 4.5, height: 4.5)
                Text(L10n.s("Ready to refresh"))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .font(DroppyUI.font(9.5, .medium))
        .frame(height: 14)
    }

    private var liveProgressStrip: some View {
        let total = max(1, cliProxy.totalFetchCount)
        let done = min(total, cliProxy.completedFetchCount)
        let frac = Double(done) / Double(total)

        return HStack(spacing: 10) {
            Text(L10n.f("Fetching quotas · %lld of %lld", done, total))
                .font(DroppyUI.font(10, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            CleanProgressBar(fraction: frac, tint: Color(hex: "#38BDF8"), height: 3.5)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: frac)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .notchSurface(corner: 8)
    }

    // MARK: - Provider Filter Bar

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
            for win in account.windows {
                if let cur = entry.lowest {
                    if win.remainingFraction < cur { entry.lowest = win.remainingFraction }
                } else {
                    entry.lowest = win.remainingFraction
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

    private func providerFilterBar(
        _ providers: [ProviderSummary],
        activeProvider: String?,
        totalCount: Int
    ) -> some View {
        UsageFilterFlow(spacing: 4) {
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    .font(DroppyUI.font(10.5, isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : DroppyUI.textSecondary)
                if let count {
                    Text("\(count)")
                        .font(DroppyUI.number(9.5, .medium))
                        .foregroundStyle(isSelected ? .white.opacity(0.72) : DroppyUI.textTertiary)
                }
            }
            .padding(.horizontal, 8.5)
            .frame(height: 21)
            .background(isSelected ? Color.white.opacity(0.13) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Provider chips wrap onto another row instead of disappearing behind a
    /// horizontal scroll, so every provider stays visible and tappable.
    private struct UsageFilterFlow: Layout {
        var spacing: CGFloat = 4

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width ?? .infinity
            var x: CGFloat = 0
            var y: CGFloat = 0
            var rowHeight: CGFloat = 0
            var widest: CGFloat = 0
            for view in subviews {
                let size = view.sizeThatFits(.unspecified)
                if x > 0, x + size.width > width {
                    x = 0
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                x += size.width + spacing
                widest = max(widest, x - spacing)
                rowHeight = max(rowHeight, size.height)
            }
            return CGSize(width: min(widest, width), height: y + rowHeight)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var x = bounds.minX
            var y = bounds.minY
            var rowHeight: CGFloat = 0
            for view in subviews {
                let size = view.sizeThatFits(.unspecified)
                if x > bounds.minX, x + size.width > bounds.maxX {
                    x = bounds.minX
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                view.place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
        }
    }

    // MARK: - Accounts

    @ViewBuilder
    private func limitsSection(snapshot: CLIProxySnapshot?, activeProvider: String?, cooling: Bool) -> some View {
        if !cliProxy.hasKey {
            connectCard
        } else {
            if let error = cliProxy.errorMessage {
                errorBanner(error, cooling: cooling)
            }

            if let snap = snapshot {
                let allOrdered = Self.sortedAccounts(snap.accounts)
                let visible: [CLIProxyAccountLimit] = {
                    guard let activeProvider else { return allOrdered }
                    return allOrdered.filter { $0.provider == activeProvider }
                }()

                if visible.isEmpty {
                    emptyAccountsCard(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                } else {
                    ForEach(visible) { account in
                        accountCard(
                            account,
                            referenceDate: snap.fetchedAt,
                            isUpdating: cliProxy.loadingAccountIDs.contains(account.id),
                            cooling: cooling
                        )
                    }
                }
            } else if cliProxy.isLoading {
                loadingPlaceholders
            } else {
                readyToRefreshCard
            }
        }
    }

    private func errorBanner(_ error: String, cooling: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DroppyUI.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(error)
                    .font(DroppyUI.font(10.5))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !cooling {
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.font(9.5))
                        .foregroundStyle(DroppyUI.amber.opacity(0.78))
                }
            }
            Spacer(minLength: 4)
            CooldownGate(retryAfter: cliProxy.retryAfter) { dynamicCooling in
                Button(L10n.s("Retry")) {
                    triggerManualRefresh()
                }
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.font(10, .semibold))
                .foregroundStyle(DroppyUI.amber)
                .disabled(previewMode || dynamicCooling)
                .opacity(dynamicCooling ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rSmall)
        .help(error)
    }

    private func emptyAccountsCard(_ message: String) -> some View {
        Text(message)
            .font(DroppyUI.font(11))
            .foregroundStyle(DroppyUI.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface()
    }

    private var readyToRefreshCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: -6) {
                    AgentToolTile(tool: "claude", size: 22)
                    AgentToolTile(tool: "codex", size: 22)
                    AgentToolTile(tool: "antigravity", size: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("CLIProxyAPI ready"))
                        .font(DroppyUI.font(12, .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    Text(L10n.s("Press Refresh when you want to fetch live account quotas."))
                        .font(DroppyUI.font(10.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                Spacer()
                CooldownGate(retryAfter: cliProxy.retryAfter) { dynamicCooling in
                    Button {
                        triggerManualRefresh()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                            Text(L10n.s("Refresh now"))
                        }
                        .font(DroppyUI.font(10.5, .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(previewMode || dynamicCooling)
                    .opacity(dynamicCooling ? 0.5 : 1)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: -6) {
                    AgentToolTile(tool: "claude", size: 22)
                    AgentToolTile(tool: "codex", size: 22)
                    AgentToolTile(tool: "antigravity", size: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Connect CLIProxyAPI"))
                        .font(DroppyUI.font(12, .semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("See remaining quotas for all your accounts here."))
                        .font(DroppyUI.font(10.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                Spacer()
                Button(L10n.s("Connect…")) {
                    island?.lastInteraction = Date()
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
                }
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.font(10.5, .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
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
                            .frame(height: 36)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                            .frame(height: 36)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface(corner: 12)
            }
        }
    }

    // MARK: - Account card

    private func accountCard(
        _ account: CLIProxyAccountLimit,
        referenceDate: Date,
        isUpdating: Bool,
        cooling: Bool
    ) -> some View {
        let handle = Self.splitHandle(account.displayName)
        // Low quota is encoded on the tiles and the header tag; tying a whole
        // card to it would wash the calm surface red twice over.
        let cardTint = cardTint(for: account)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AgentToolTile(tool: account.provider, size: 22)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 0) {
                        Text(handle.primary)
                            .font(DroppyUI.font(12, .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                        if let domain = handle.domain {
                            Text(domain)
                                .font(DroppyUI.font(10.5))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)

                    Text(metaSubtitle(for: account))
                        .font(DroppyUI.font(10))
                        .foregroundStyle(subtitleColor(for: account))
                        .lineLimit(1)
                        .help(metaSubtitle(for: account))
                }

                Spacer(minLength: 6)

                trailingAccountStatus(account: account, isUpdating: isUpdating)
            }

            if !account.windows.isEmpty {
                quotaTilesGrid(
                    account.windows,
                    provider: account.provider,
                    accountName: account.displayName,
                    referenceDate: referenceDate
                )

                if let note = statusNote(for: account) {
                    statusNoteRow(note.text, tint: note.tint)
                }
            } else if isUpdating {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(L10n.s("Loading quota…"))
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let err = account.quotaError, !err.isEmpty {
                quotaErrorRow(err, cooling: cooling)
            } else if account.status == .active || isCoolingDown(account.status) {
                emptyWindowsRow(for: account, cooling: cooling)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: cardTint, highlighted: cardTint != nil, corner: 12)
    }

    private func quotaTilesGrid(
        _ windows: [CLIProxyLimitWindow],
        provider: String,
        accountName: String,
        referenceDate: Date
    ) -> some View {
        Group {
            if windows.count <= 3 {
                HStack(spacing: 6) {
                    ForEach(windows) { win in
                        quotaTile(
                            win,
                            provider: provider,
                            accountName: accountName,
                            referenceDate: referenceDate,
                            compact: windows.count == 3
                        )
                    }
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(windows) { win in
                        quotaTile(
                            win,
                            provider: provider,
                            accountName: accountName,
                            referenceDate: referenceDate,
                            compact: false
                        )
                    }
                }
            }
        }
    }

    private func quotaTile(
        _ win: CLIProxyLimitWindow,
        provider: String,
        accountName: String,
        referenceDate: Date,
        compact: Bool
    ) -> some View {
        let level = Self.quotaLevel(win.remainingFraction)
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let numberColor = quotaNumberColor(remainingFraction: win.remainingFraction)
        let title = shortWindowTitle(win.label)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(title)
                    .font(DroppyUI.font(compact ? 9.5 : 10, .medium))
                    .foregroundStyle(level == .normal ? DroppyUI.textSecondary : numberColor.opacity(0.9))
                    .lineLimit(1)

                Spacer(minLength: 2)

                resetCountdown(win, referenceDate: referenceDate, compact: compact)
            }

            Text("\(win.remainingPercent)%")
                .font(DroppyUI.display(compact ? 14 : 15.5, .semibold).monospacedDigit())
                .foregroundStyle(numberColor)

            CleanProgressBar(fraction: win.remainingFraction, tint: barColor, height: 4)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: win.remainingFraction)
        }
        .padding(.horizontal, compact ? 7.5 : 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tileFill(level), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay {
            if level != .normal {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(tileStroke(level), lineWidth: 0.75)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(
            Self.quotaAccessibilityLabel(
                provider: provider,
                account: accountName,
                window: title,
                percent: win.remainingPercent,
                level: level,
                reset: Self.resetPhrase(for: win, now: Date(), referenceDate: referenceDate)
            )
        ))
    }

    /// The countdown alone ticks, once a minute, from the local clock. The
    /// percentage and bars stay put until the next manual refresh.
    @ViewBuilder
    private func resetCountdown(
        _ win: CLIProxyLimitWindow,
        referenceDate: Date,
        compact: Bool
    ) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            switch Self.resetState(for: win, now: context.date, referenceDate: referenceDate) {
            case .none:
                EmptyView()
            case .resetting:
                Text(L10n.s("Resetting"))
                    .font(DroppyUI.number(compact ? 9.5 : 10, .medium))
                    .foregroundStyle(DroppyUI.amber)
                    .lineLimit(1)
                    .fixedSize()
            case .counting(let seconds):
                Text(Self.compactDuration(seconds))
                    .font(DroppyUI.number(compact ? 9.5 : 10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func trailingAccountStatus(account: CLIProxyAccountLimit, isUpdating: Bool) -> some View {
        if isUpdating {
            ProgressView().controlSize(.mini)
        } else {
            switch account.status {
            case .active:
                if account.windows.isEmpty {
                    Text(L10n.s("Connected"))
                        .font(DroppyUI.font(10, .medium))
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
            .font(DroppyUI.font(10, .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }

    private func statusNote(for account: CLIProxyAccountLimit) -> (text: String, tint: Color)? {
        switch account.status {
        case .coolingDown(let detail):
            guard let detail, !detail.isEmpty else { return nil }
            return (detail, DroppyUI.amber)
        case .unavailable(let detail):
            guard let detail, !detail.isEmpty else { return nil }
            return (detail, DroppyUI.test)
        case .active, .disabled:
            return nil
        }
    }

    private func statusNoteRow(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(tint)
            Text(text)
                .font(DroppyUI.font(10))
                .foregroundStyle(tint.opacity(0.9))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(text)
    }

    /// Active or cooling-down accounts with no windows yet: say what is
    /// missing and make the one manual action obvious.
    private func emptyWindowsRow(for account: CLIProxyAccountLimit, cooling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.s("No quota windows reported for this account."))
                .font(DroppyUI.font(10))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !cooling {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.font(9.5, .medium))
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
                Text(message)
                    .font(DroppyUI.font(10, .medium))
                    .foregroundStyle(DroppyUI.test.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !cooling {
                Text(L10n.s("Refresh to update"))
                    .font(DroppyUI.font(9.5, .medium))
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

    // MARK: - Helpers

    static func splitHandle(_ raw: String) -> (primary: String, domain: String?) {
        guard let at = raw.firstIndex(of: "@"), at > raw.startIndex else {
            return (raw, nil)
        }
        return (String(raw[..<at]), String(raw[at...]))
    }

    private func metaSubtitle(for account: CLIProxyAccountLimit) -> String {
        // Plan first: the status itself is a badge, and a long cooldown reason
        // reads better in the note under the cached windows.
        if let plan = account.plan, !plan.isEmpty {
            return "\(account.provider) · \(Self.planLabel(plan))"
        }
        if case .coolingDown(let detail) = account.status, let detail, !detail.isEmpty {
            return "\(account.provider) · \(detail)"
        }
        return account.provider
    }

    private func subtitleColor(for account: CLIProxyAccountLimit) -> Color {
        if case .unavailable = account.status { return DroppyUI.test.opacity(0.85) }
        if case .coolingDown = account.status { return DroppyUI.amber.opacity(0.85) }
        return DroppyUI.textTertiary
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
        case let p where p.contains("claude"): Color(hex: "#E88D67")
        case let p where p.contains("codex") || p.contains("openai"): Color(hex: "#7C8CFF")
        case let p where p.contains("antigravity"): Color(hex: "#38BDF8")
        case let p where p.contains("gemini"): Color(hex: "#60A5FA")
        case let p where p.contains("devin"): Color(hex: "#2DD4BF")
        default: Color(hex: "#A78BFA")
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
            for win in account.windows {
                let pct = win.remainingPercent
                lowest = min(lowest ?? pct, pct)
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

    private func tileFill(_ level: QuotaLevel) -> Color {
        switch level {
        case .normal: Color.white.opacity(0.035)
        case .low: DroppyUI.amber.opacity(0.075)
        case .critical: DroppyUI.test.opacity(0.09)
        }
    }

    private func tileStroke(_ level: QuotaLevel) -> Color {
        switch level {
        case .normal: Color.clear
        case .low: DroppyUI.amber.opacity(0.28)
        case .critical: DroppyUI.test.opacity(0.35)
        }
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

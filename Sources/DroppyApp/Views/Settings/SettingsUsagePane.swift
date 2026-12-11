import AppKit
import SwiftUI

/// Consolidated usage dashboard inside Settings. Account limits (CLIProxyAPI
/// quotas) come first because they are live and need attention; the local
/// activity report (tokens, agent time, models, projects, workspace, notes,
/// recipes) follows, and its time range scopes that report alone.
///
/// Quotas are fetched only from the explicit Refresh quotas and Connect
/// controls. Nothing here fetches on appear, on a range change or on a timer;
/// the cached snapshot stays on screen when a fetch fails.
struct SettingsUsagePane: View {
    @EnvironmentObject private var model: SettingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var cliProxy: CLIProxyStore
    @State private var window: UsageWindow
    @State private var report: UsageReport
    @State private var isLoading: Bool
    @State private var showAllModels = false
    @State private var showAllProjects = false
    @State private var managementKeyDraft = ""
    @State private var urlDraft: String
    private let previewReport: UsageReport?
    private let notesProvider: @MainActor () -> [IslandNote]

    @MainActor
    init(
        store: DroppyStore? = nil,
        cliProxy: CLIProxyStore? = nil,
        previewReport: UsageReport? = nil
    ) {
        let resolvedProxy = cliProxy ?? .shared
        let initialWindow = previewReport?.window ?? .sevenDays
        self.previewReport = previewReport
        self.cliProxy = resolvedProxy
        self.notesProvider = { store?.notes ?? [] }
        _window = State(initialValue: initialWindow)
        _report = State(initialValue: previewReport ?? .empty(window: initialWindow))
        _isLoading = State(initialValue: previewReport == nil)
        _urlDraft = State(initialValue: resolvedProxy.baseURL)
    }

    var body: some View {
        SPage {
            SHero(route: .usage, subtitle: L10n.s("Account limits, tokens, and local activity on this Mac"))

            accountLimitsSection
            localActivityHeader
            overviewSection
            agentsSection
            modelsSection
            projectsSection
            workspaceSection
            footnote
        }
        .task {
            guard previewReport == nil else { return }
            // Never auto-fetch CLIProxyAPI on open — only check Keychain status.
            await cliProxy.syncKeyStatusOffMain()
        }
        .task(id: window) {
            guard previewReport == nil else { return }
            await reload(window: window)
        }
    }

    // MARK: - Account limits (CLIProxyAPI)

    private var accountLimitsSection: some View {
        SSection(
            title: L10n.s("Account limits"),
            subtitle: cliProxy.hasKey
                ? L10n.s("Live quotas from your local CLIProxyAPI accounts.")
                : L10n.s("Connect CLIProxyAPI to see remaining quotas for all your accounts.")
        ) {
            if !cliProxy.hasKey {
                connectCard
            } else {
                // Display-only timelines: they never start a request. The
                // one-second cadence while a 429 cooldown is active is scoped
                // to the status card alone, so the account rows are not
                // re-rendered every second; countdowns tick once a minute.
                TimelineView(.periodic(from: .now, by: cliProxy.isQuotaRefreshCoolingDown ? 1 : 60)) { context in
                    quotaStatusCard(now: context.date)
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    accountsContent(now: context.date)
                }
                connectedFooter(cliProxy.snapshot)
            }
        }
    }

    private var connectCard: some View {
        SCard {
            SRow(title: L10n.s("Proxy address"), help: L10n.s("Default CLIProxyAPI address on this Mac.")) {
                TextField(CLIProxySettings.defaultBaseURL, text: $urlDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .accessibilityLabel(L10n.s("Proxy address"))
            }
            SRow(
                title: L10n.s("Management key"),
                subtitle: L10n.s("Stored only in this Mac’s Keychain (local.febose.droppy.cliproxy)."),
                height: 64
            ) {
                HStack(spacing: 8) {
                    SecureField(L10n.s("Paste management key"), text: $managementKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 190)
                        .accessibilityLabel(L10n.s("Management key"))
                        .onSubmit { connectCLIProxy() }
                    Button(L10n.s("Connect & fetch quotas")) { connectCLIProxy() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(cliProxy.isLoading || previewReport != nil || trimmedKey.isEmpty)
                        .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
                }
            }
            if let error = cliProxy.errorMessage {
                inlineMessage(error, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.caution)
                    .overlay(alignment: .top) { SRowSeparator() }
            }
        }
    }

    /// The one quota status card: age, stale tint, fetch progress, 429 cooldown,
    /// the last error, and the only section-level fetch control. Cached data is
    /// never hidden because a refresh failed.
    private func quotaStatusCard(now: Date) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 10) {
                    quotaStatusGlyph(now: now)
                    VStack(alignment: .leading, spacing: 3) {
                        quotaStatusHeadline(now: now)
                        quotaStatusDetail()
                    }
                    Spacer(minLength: 8)
                    refreshQuotasButton(now: now)
                }
                if cliProxy.isLoading, cliProxy.totalFetchCount > 0 {
                    CleanProgressBar(
                        fraction: fetchProgress,
                        tint: DroppyUI.Palette.usageSky,
                        height: 4,
                        trackOpacity: 0.10
                    )
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var fetchProgress: Double {
        let total = max(cliProxy.totalFetchCount, cliProxy.completedFetchCount)
        guard total > 0 else { return 0 }
        return min(1, Double(cliProxy.completedFetchCount) / Double(total))
    }

    private func quotaStatusGlyph(now: Date) -> some View {
        let tint = quotaStatusTint(now: now)
        return ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.14))
                .frame(width: 24, height: 24)
            if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: quotaStatusSymbol(now: now))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .accessibilityHidden(true)
    }

    private func quotaStatusSymbol(now: Date) -> String {
        if cliProxy.isQuotaRefreshCoolingDown { return "clock.fill" }
        if cliProxy.errorMessage != nil, cliProxy.snapshot == nil { return "exclamationmark.triangle.fill" }
        if let snap = cliProxy.snapshot, isStale(snap, now: now) { return "exclamationmark.triangle.fill" }
        return "gauge.with.dots.needle.bottom.50percent"
    }

    private func quotaStatusTint(now: Date) -> Color {
        if cliProxy.isLoading { return DroppyUI.Palette.usageSky }
        if cliProxy.isQuotaRefreshCoolingDown { return DroppyUI.caution }
        if cliProxy.errorMessage != nil { return DroppyUI.danger }
        if let snap = cliProxy.snapshot, isStale(snap, now: now) { return DroppyUI.caution }
        return SettingsMetrics.secondary
    }

    @ViewBuilder
    private func quotaStatusHeadline(now: Date) -> some View {
        if cliProxy.isLoading {
            Text(quotaLoadingText)
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(SettingsMetrics.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        } else if cliProxy.isQuotaRefreshCoolingDown {
            Text(cooldownText(now: now))
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(DroppyUI.caution)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        } else if let snap = cliProxy.snapshot {
            quotaSnapshotStatus(snap, now: now)
        } else if cliProxy.errorMessage != nil {
            Text(L10n.s("Failed"))
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(DroppyUI.danger)
        } else {
            Text(L10n.s("Quotas haven’t been fetched yet. Use Refresh quotas when you want them."))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func quotaStatusDetail() -> some View {
        if !cliProxy.isLoading, let error = cliProxy.errorMessage {
            Text(error)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.Palette.errorText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func quotaSnapshotStatus(_ snap: CLIProxySnapshot, now: Date) -> some View {
        let stale = isStale(snap, now: now)
        let age = Self.compactAge(since: snap.fetchedAt, now: now)
        return Text(stale
                    ? L10n.f("Stale · fetched %@ ago · quotas update only when you ask", age)
                    : L10n.f("Fetched %@ ago · quotas update only when you ask", age))
            .font(DroppyUI.emphasisFont(stale ? .medium : .regular))
            .foregroundStyle(stale ? DroppyUI.caution : SettingsMetrics.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func isStale(_ snap: CLIProxySnapshot, now: Date) -> Bool {
        now.timeIntervalSince(snap.fetchedAt) >= Self.quotaStaleAfter
    }

    private var quotaLoadingText: String {
        let total = max(cliProxy.totalFetchCount, cliProxy.completedFetchCount)
        guard total > 0 else { return L10n.s("Reading account limits from CLIProxyAPI…") }
        return L10n.f("Fetching quotas · %lld of %lld", cliProxy.completedFetchCount, total)
    }

    private func cooldownText(now: Date) -> String {
        let seconds = max(0, cliProxy.retryAfter?.timeIntervalSince(now) ?? 0)
        return L10n.f("Cooling down · try again in %@", CLIProxyError.retryAfterLabel(seconds))
    }

    /// A cooling 429 or an in-flight sweep disables the control; the store also
    /// refuses the press, so this is only the visible half of the rule.
    private var canRefreshQuotas: Bool {
        previewReport == nil && !cliProxy.isLoading && !cliProxy.isQuotaRefreshCoolingDown
    }

    /// The single quota fetch entry point in this pane. Both the status card's
    /// button and the zero-account state call it; nothing else does.
    private func refreshQuotas() {
        guard canRefreshQuotas else { return }
        Task { await cliProxy.refreshIfConfigured(force: true) }
    }

    private func refreshQuotasButton(now: Date) -> some View {
        let coolingDown = cliProxy.isQuotaRefreshCoolingDown
        return Button {
            refreshQuotas()
        } label: {
            HStack(spacing: 5) {
                if cliProxy.isLoading {
                    ProgressView().controlSize(.mini)
                } else if coolingDown {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 10, weight: .semibold))
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(L10n.s("Refresh quotas"))
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canRefreshQuotas)
        .opacity(coolingDown && !cliProxy.isLoading ? 0.55 : 1)
        .help(L10n.s("Fetches account quotas from CLIProxyAPI now."))
        .accessibilityLabel(L10n.s("Refresh quotas"))
        .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
        .accessibilityValue(Text(coolingDown ? cooldownText(now: now) : ""))
    }

    @ViewBuilder
    private func accountsContent(now: Date) -> some View {
        if let snap = cliProxy.snapshot {
            if snap.accounts.isEmpty {
                SCard {
                    VStack(alignment: .leading, spacing: 8) {
                        emptyRow(
                            L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."),
                            detail: L10n.s("Add an account in CLIProxyAPI, then refresh quotas.")
                        )
                        if canRefreshQuotas {
                            Button(L10n.s("Refresh quotas")) { refreshQuotas() }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.info)
                                .padding(.horizontal, 14)
                                .padding(.bottom, 12)
                                .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
                        }
                    }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(providerGroups(snap.accounts)) { group in
                        providerGroupCard(group, now: now)
                    }
                }
            }
        }
    }

    private func connectedFooter(_ snapshot: CLIProxySnapshot?) -> some View {
        let label: String
        if cliProxy.errorMessage != nil || snapshot == nil {
            label = L10n.s("Management key saved")
        } else if let snapshot, !snapshot.accounts.isEmpty {
            label = L10n.f("%@ · %@", L10n.s("Connected"), snapshot.accountCountLabel)
        } else {
            label = L10n.s("Connected")
        }
        return HStack(spacing: 10) {
            Text(label)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
            Spacer()
            Button(L10n.s("Disconnect")) {
                managementKeyDraft = ""
                cliProxy.disconnect()
            }
            .buttonStyle(.plain)
            .font(DroppyUI.bodyFont(.medium))
            .foregroundStyle(SettingsMetrics.secondary)
            .fixedSize()
        }
        .padding(.horizontal, 10)
    }

    // MARK: - Account grouping

    /// One provider's accounts, ordered worst first so the most constrained
    /// provider reads at the top of the section.
    private struct ProviderGroup: Identifiable {
        let id: String
        let provider: String
        let accounts: [CLIProxyAccountLimit]
        let worstFraction: Double?
    }

    private func clampedRemaining(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return 0 }
        return max(0, min(1, fraction))
    }

    private func lowestWindowFraction(of account: CLIProxyAccountLimit) -> Double? {
        account.windows.map { clampedRemaining($0.remainingFraction) }.min()
    }

    /// Worst window first; ties keep the provider's own order.
    private func orderedWindows(_ windows: [CLIProxyLimitWindow]) -> [CLIProxyLimitWindow] {
        windows.enumerated()
            .sorted { lhs, rhs in
                let left = clampedRemaining(lhs.element.remainingFraction)
                let right = clampedRemaining(rhs.element.remainingFraction)
                if left != right { return left < right }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private func accountOrder(_ lhs: CLIProxyAccountLimit, _ rhs: CLIProxyAccountLimit) -> Bool {
        let left = lowestWindowFraction(of: lhs)
        let right = lowestWindowFraction(of: rhs)
        switch (left, right) {
        case let (l?, r?):
            if l != r { return l < r }
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            break
        }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    private func groupOrder(_ lhs: ProviderGroup, _ rhs: ProviderGroup) -> Bool {
        switch (lhs.worstFraction, rhs.worstFraction) {
        case let (l?, r?):
            if l != r { return l < r }
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            break
        }
        return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
    }

    private func providerGroups(_ accounts: [CLIProxyAccountLimit]) -> [ProviderGroup] {
        Dictionary(grouping: accounts) { $0.provider }
            .map { provider, list in
                let ordered = list.sorted(by: accountOrder)
                return ProviderGroup(
                    id: provider,
                    provider: provider,
                    accounts: ordered,
                    worstFraction: ordered.compactMap { lowestWindowFraction(of: $0) }.min()
                )
            }
            .sorted(by: groupOrder)
    }

    private func providerAccent(_ provider: String) -> Color {
        switch provider.lowercased() {
        case let p where p.contains("claude"): DroppyUI.Palette.providerClaude
        case let p where p.contains("codex") || p.contains("openai"): DroppyUI.Palette.providerCodex
        case let p where p.contains("antigravity"): DroppyUI.Palette.usageSky
        case let p where p.contains("gemini"): DroppyUI.Palette.screenshotBlue
        case let p where p.contains("devin"): DroppyUI.Palette.providerDevin
        default: DroppyUI.Palette.integrationLavender
        }
    }

    private func providerGroupCard(_ group: ProviderGroup, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            providerGroupHeader(group)
            SCard {
                LazyVStack(spacing: 0) {
                    ForEach(group.accounts) { account in
                        accountCard(
                            account,
                            now: now,
                            isUpdating: cliProxy.loadingAccountIDs.contains(account.id)
                        )
                    }
                }
            }
        }
    }

    private func providerGroupHeader(_ group: ProviderGroup) -> some View {
        HStack(spacing: 8) {
            AgentToolTile(tool: group.provider, size: 18)
            Text(group.provider)
                .font(DroppyUI.emphasisFont(.semibold))
                .lineLimit(1)
            if group.accounts.count > 1 {
                Text(L10n.f("%lld accounts", group.accounts.count))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            if let worst = group.worstFraction {
                percentPill(worst)
            }
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func percentPill(_ fraction: Double) -> some View {
        let clamped = clampedRemaining(fraction)
        let pct = Int((clamped * 100).rounded())
        let tint = quotaBarColor(remainingFraction: clamped)
        return Text(L10n.f("%lld%% left", pct))
            .font(DroppyUI.bodyFont(.bold))
            .monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    // MARK: - One account

    private func accountCard(_ account: CLIProxyAccountLimit, now: Date, isUpdating: Bool) -> some View {
        let detail = accountStatusDetail(account)
        return VStack(alignment: .leading, spacing: 10) {
            accountHeader(account, isUpdating: isUpdating)

            if let detail {
                accountStatusLine(text: detail.text, symbol: detail.symbol, tint: detail.tint)
            }

            if account.windows.isEmpty {
                emptyWindowsBlock(account, isUpdating: isUpdating, hasStatusDetail: detail != nil)
            } else {
                let ordered = orderedWindows(account.windows)
                if let hero = ordered.first {
                    quotaHero(hero, now: now)
                }
                if ordered.count > 1 {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(ordered.dropFirst()) { win in
                            compactQuotaRow(win, now: now)
                        }
                    }
                }
                if let error = account.quotaError {
                    accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.caution)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    private func accountHeader(_ account: CLIProxyAccountLimit, isUpdating: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                AgentToolTile(tool: account.provider, size: 26)
                Circle()
                    .fill(statusColor(for: account.status))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(SettingsMetrics.card, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 6) {
                Text(account.displayNameForDisplay)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.displayNameForDisplay)
                if let plan = account.plan, !plan.isEmpty {
                    Text(plan.uppercased())
                        .font(DroppyUI.captionFont(.bold))
                        .tracking(0.4)
                        .foregroundStyle(providerAccent(account.provider))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(plan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(providerAccent(account.provider).opacity(0.16), in: Capsule())
                }
            }

            Spacer(minLength: 8)

            if isUpdating {
                syncingBadge
            } else if let badge = statusLabel(for: account.status) {
                statusBadge(badge, tint: statusColor(for: account.status))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var syncingBadge: some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.mini)
            Text(L10n.s("Syncing"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.activity)
        }
        .fixedSize()
    }

    private func statusBadge(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    @ViewBuilder
    private func emptyWindowsBlock(_ account: CLIProxyAccountLimit, isUpdating: Bool, hasStatusDetail: Bool) -> some View {
        if isUpdating {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(L10n.s("Loading quota…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        } else if let error = account.quotaError {
            accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.caution)
        } else if !hasStatusDetail {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("No quota windows reported for this account."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
                Text(L10n.s("CLIProxyAPI may not expose limits for this provider."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary.opacity(0.8))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func accountStatusDetail(_ account: CLIProxyAccountLimit) -> (text: String, symbol: String, tint: Color)? {
        switch account.status {
        case .active:
            return nil
        case .coolingDown(let message):
            return (
                trimmed(message) ?? L10n.s("This account is cooling down before its quota resets."),
                "clock.fill",
                DroppyUI.caution
            )
        case .disabled:
            return (
                L10n.s("This account is disabled in CLIProxyAPI."),
                "pause.circle.fill",
                DroppyUI.Palette.disabledGray
            )
        case .unavailable(let message):
            return (
                trimmed(message) ?? L10n.s("CLIProxyAPI can’t use this account right now."),
                "exclamationmark.triangle.fill",
                DroppyUI.danger
            )
        }
    }

    private func trimmed(_ message: String?) -> String? {
        guard let value = message?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private func accountStatusLine(text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(tint.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    /// The worst window, given the space it deserves: a large remaining
    /// percentage, a full-width bar and the reset countdown.
    private func quotaHero(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let fraction = clampedRemaining(win.remainingFraction)
        let tint = quotaBarColor(remainingFraction: fraction)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(win.label)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                    .help(win.label)
                Spacer(minLength: 4)
                Text(L10n.f("%lld%% left", win.remainingPercent))
                    .font(DroppyUI.font(20, .semibold, rounded: true))
                    .monospacedDigit()
                    .foregroundStyle(fraction <= 0.25 ? tint : Color.white)
                    .fixedSize()
            }
            CleanProgressBar(fraction: fraction, tint: tint, height: 6, trackOpacity: 0.12)
            if let countdown = win.resetCountdown(now: now) {
                Text(L10n.f("Resets in %@", countdown))
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quotaBarAccessibilityLabel(win, now: now))
    }

    /// Every window after the worst one stays comparable but compact.
    private func compactQuotaRow(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let fraction = clampedRemaining(win.remainingFraction)
        let tint = quotaBarColor(remainingFraction: fraction)
        return HStack(spacing: 8) {
            Text(win.label)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
                .help(win.label)
            CleanProgressBar(fraction: fraction, tint: tint, height: 4, trackOpacity: 0.10)
            Text(L10n.f("%lld%% left", win.remainingPercent))
                .font(DroppyUI.bodyFont(.medium))
                .monospacedDigit()
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize()
            if let countdown = win.resetCountdown(now: now) {
                Text(L10n.f("Resets in %@", countdown))
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quotaBarAccessibilityLabel(win, now: now))
    }

    private func quotaBarAccessibilityLabel(_ win: CLIProxyLimitWindow, now: Date) -> String {
        var parts = [L10n.f("%@ quota, %lld%% left", win.label, win.remainingPercent)]
        if let countdown = win.resetCountdown(now: now) {
            parts.append(L10n.f("Resets in %@", countdown))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Local activity header

    /// Separates the live quotas above from the local report below, and owns
    /// the range picker so it visibly scopes only this report.
    private var localActivityHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle()
                .fill(SettingsMetrics.separator)
                .frame(height: 1)
                .padding(.horizontal, 10)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.s("Local activity"))
                    .font(DroppyUI.emphasisFont(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.s("Tokens, sessions and minutes from logs on this Mac. The time range applies here only."))
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 10)

            HStack(spacing: 8) {
                Picker(L10n.s("Time range"), selection: $window) {
                    ForEach(UsageWindow.allCases) { option in
                        Text(L10n.s(option.rawValue)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)
                .disabled(previewReport != nil)
                .accessibilityLabel(L10n.s("Time range"))
                .accessibilityHint(L10n.s("Applies to the local report only."))

                Spacer(minLength: 8)

                refreshReportButton
                copyReportButton
            }
            .padding(.leading, 10)

            reportStatusLine
        }
        .padding(.bottom, 20)
    }

    private var refreshReportButton: some View {
        Button {
            guard previewReport == nil, !isLoading else { return }
            Task { await reload(window: window) }
        } label: {
            HStack(spacing: 5) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(L10n.s("Refresh report"))
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading || previewReport != nil)
        .help(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
        .accessibilityLabel(L10n.s("Refresh report"))
        .accessibilityHint(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
    }

    private var copyReportButton: some View {
        Button {
            copyReport()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                Text(L10n.s("Copy report"))
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L10n.s("Copy a Markdown summary without local file paths"))
        .accessibilityLabel(L10n.s("Copy report"))
        .accessibilityHint(L10n.s("Copy a Markdown summary without local file paths"))
    }

    /// The local report's own freshness. It updates only when `reload` runs;
    /// quotas keep their separate status card above.
    private var reportStatusLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .accessibilityHidden(true)

            if previewReport != nil {
                Text(L10n.s("Preview report · sample data"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
            } else if isLoading {
                ProgressView()
                    .controlSize(.mini)
                Text(L10n.s("Updating local report…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(L10n.f("Report updated %@ ago · local only",
                                Self.compactAge(since: report.generatedAt, now: context.date)))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Overview

    private var overviewSection: some View {
        SSection(title: L10n.s("Overview")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                metricCard(
                    title: L10n.s("Total tokens"),
                    value: report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total),
                    detail: report.tokens.isEmpty
                        ? L10n.s("No tokens")
                        : L10n.f("In %@ · Cache %@ · Out %@",
                                 UsageFormatting.compact(report.tokens.input),
                                 UsageFormatting.compact(report.tokens.cachedRead + report.tokens.cacheWrite),
                                 UsageFormatting.compact(report.tokens.output)),
                    symbol: "waveform.path.ecg",
                    accent: DroppyUI.Palette.usageSky
                )

                metricCard(
                    title: L10n.s("Agent time"),
                    value: UsageFormatting.minutes(report.summary.agentMinutes),
                    detail: L10n.f("%lld sessions", report.summary.sessions),
                    symbol: "sparkles",
                    accent: DroppyUI.success
                )

                metricCard(
                    title: L10n.s("Hands on"),
                    value: report.summary.handsOnMinutes.map(UsageFormatting.minutes) ?? "—",
                    detail: report.summary.leverage.map { L10n.f("Leverage %.1f×", $0) }
                        ?? L10n.s("Measured only on hooked sessions"),
                    symbol: "hand.raised.fill",
                    accent: DroppyUI.caution
                )

                metricCard(
                    title: L10n.s("Shipped"),
                    value: L10n.f("%lld commits", report.summary.commits),
                    detail: L10n.f("%lld step-ins", report.summary.stepIns),
                    symbol: "arrow.triangle.branch",
                    accent: DroppyUI.Palette.integrationLavender
                )
            }
        }
    }

    // MARK: - Local report sections

    private var agentsSection: some View {
        SSection(title: L10n.s("By agent")) {
            SCard {
                if report.byAgent.isEmpty {
                    emptyRow(L10n.s("No agent activity in this window."))
                } else {
                    ForEach(report.byAgent) { bucket in
                        bucketRow(bucket, symbol: agentSymbol(for: bucket.name), showBreakdown: true)
                    }
                }
            }
        }
    }

    private var modelsSection: some View {
        let limit = showAllModels ? report.byModel.count : 6
        let visible = Array(report.byModel.prefix(limit))
        return SSection(title: L10n.s("By model")) {
            SCard {
                if visible.isEmpty {
                    emptyRow(L10n.s("No model token logs in this window."))
                } else {
                    ForEach(visible) { bucket in
                        bucketRow(bucket, symbol: "cpu", showBreakdown: true)
                    }
                    if report.byModel.count > 6 {
                        expandRow(
                            showingAll: showAllModels,
                            total: report.byModel.count
                        ) { showAllModels.toggle() }
                    }
                }
            }
        }
    }

    private var projectsSection: some View {
        let limit = showAllProjects ? report.byProject.count : 8
        let visible = Array(report.byProject.prefix(limit))
        return SSection(
            title: L10n.s("By project"),
            subtitle: L10n.s("Folder names only; full paths stay off exports.")
        ) {
            SCard {
                if visible.isEmpty {
                    emptyRow(L10n.s("No project activity in this window."))
                } else {
                    ForEach(visible) { bucket in
                        bucketRow(bucket, symbol: "folder.fill", showBreakdown: false)
                    }
                    if report.byProject.count > 8 {
                        expandRow(
                            showingAll: showAllProjects,
                            total: report.byProject.count
                        ) { showAllProjects.toggle() }
                    }
                }
            }
            if report.hiddenFolderCount > 0 {
                HStack(spacing: 6) {
                    Text(L10n.f("%lld hidden folder(s) excluded from totals.", report.hiddenFolderCount))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.tertiary)
                    Button(L10n.s("Manage")) { model.go(.liveActivities) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.info)
                        .accessibilityHint(L10n.s("Opens the Hidden folders setting."))
                }
                .padding(.leading, 10)
            }
        }
    }

    private var workspaceSection: some View {
        let ws = report.workspace
        return SSection(
            title: L10n.s("Droppy workspace"),
            subtitle: L10n.s("Local items saved on this Mac.")
        ) {
            SCard {
                SRow(
                    title: L10n.s("Clips"),
                    subtitle: L10n.f("%lld in window · %lld pinned · %lld images · %lld files",
                                     ws.clipCount, ws.pinnedClips, ws.imageClips, ws.fileClips),
                    symbol: "clipboard.fill"
                ) {
                    Button(L10n.s("Open")) { model.go(.clipboard) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.info)
                }

                SRow(
                    title: L10n.s("Notes"),
                    subtitle: L10n.f("%lld in window · %lld open · %lld important",
                                     ws.noteCount, ws.openNotes, ws.importantNotes),
                    symbol: "note.text"
                ) {
                    Button(L10n.s("Show")) { model.openIsland(.notes) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.info)
                }

                SRow(
                    title: L10n.s("Drop Recipes & folders"),
                    subtitle: L10n.f("%lld batches · %lld files processed · %lld tracked folders",
                                     ws.recipeBatches, ws.recipeItemsProcessed, ws.trackedFolderCount),
                    symbol: "tray.and.arrow.down.fill"
                ) {
                    Button(L10n.s("Open")) { model.go(.converter) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.info)
                }
            }
        }
    }

    private var footnote: some View {
        Text(L10n.s("Read locally from CLIProxyAPI, Claude Code, Codex, T3 Code logs, and Droppy storage on this Mac."))
            .font(DroppyUI.bodyFont())
            .foregroundStyle(SettingsMetrics.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
    }

    // MARK: - Building blocks

    private func metricCard(title: String, value: String, detail: String, symbol: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22, height: 22)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(value)
                .font(DroppyUI.font(22, .semibold, rounded: true))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
            Text(detail)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(14)
        .background(
            LinearGradient(
                colors: [accent.opacity(0.08), SettingsMetrics.card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func bucketRow(_ bucket: UsageBucket, symbol: String, showBreakdown: Bool) -> some View {
        let sessionWord = bucket.sessions == 1 ? L10n.s("1 session") : L10n.f("%lld sessions", bucket.sessions)
        var parts: [String] = []
        if let sub = bucket.subtitle, !sub.isEmpty { parts.append(sub) }
        if bucket.sessions > 0 { parts.append(sessionWord) }
        if bucket.agentMinutes >= 0.5 { parts.append(UsageFormatting.minutes(bucket.agentMinutes)) }
        if bucket.commits > 0 { parts.append(L10n.f("%lld commits", bucket.commits)) }

        let tokenText = bucket.tokens.isEmpty
            ? L10n.s("No tokens")
            : L10n.f("%@ tok", UsageFormatting.compact(bucket.tokens.total))
        let breakdown = L10n.f("in %@ · cache %@ · out %@",
                               UsageFormatting.compact(bucket.tokens.input),
                               UsageFormatting.compact(bucket.tokens.cachedRead + bucket.tokens.cacheWrite),
                               UsageFormatting.compact(bucket.tokens.output))

        return SRow(
            title: bucket.name,
            subtitle: parts.isEmpty ? nil : parts.joined(separator: " · "),
            symbol: symbol,
            height: 56
        ) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(tokenText)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(bucket.tokens.isEmpty ? SettingsMetrics.tertiary : Color.white)
                    .fixedSize(horizontal: true, vertical: false)
                if showBreakdown, !bucket.tokens.isEmpty {
                    Text(breakdown)
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(breakdown)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func emptyRow(_ message: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
            if let detail {
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private func inlineMessage(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func expandRow(showingAll: Bool, total: Int, action: @escaping () -> Void) -> some View {
        Button {
            if reduceMotion {
                action()
            } else {
                withAnimation(.easeOut(duration: 0.16)) { action() }
            }
        } label: {
            HStack {
                Text(showingAll ? L10n.s("Show fewer") : L10n.f("Show all (%lld)", total))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.info)
                Spacer()
                Image(systemName: showingAll ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    private func agentSymbol(for name: String) -> String {
        switch name {
        case AgentSession.Tool.claude.rawValue: "sparkles"
        case AgentSession.Tool.codex.rawValue: "chevron.left.forwardslash.chevron.right"
        case AgentSession.Tool.t3.rawValue: "square.stack.3d.up.fill"
        default: "bolt.horizontal.circle.fill"
        }
    }

    private func statusColor(for status: CLIProxyAccountStatus) -> Color {
        switch status {
        case .active: DroppyUI.success
        case .coolingDown: DroppyUI.caution
        case .disabled: DroppyUI.Palette.disabledGray
        case .unavailable: DroppyUI.danger
        }
    }

    private func statusLabel(for status: CLIProxyAccountStatus) -> String? {
        switch status {
        case .active: nil
        case .coolingDown: L10n.s("Cooling down")
        case .disabled: L10n.s("Disabled")
        case .unavailable: L10n.s("Unavailable")
        }
    }

    private func quotaBarColor(remainingFraction: Double) -> Color {
        if remainingFraction >= 0.50 { return DroppyUI.success }
        if remainingFraction >= 0.20 { return DroppyUI.caution }
        return DroppyUI.danger
    }

    /// Quotas older than this show an amber stale line. Nothing refetches on
    /// its own; the age is only a hint to press Refresh quotas.
    private static let quotaStaleAfter: TimeInterval = 10 * 60

    private static func compactAge(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "<1m" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }

    private func copyReport() {
        var text = UsageFormatting.markdown(report, accountLimits: cliProxy.snapshot)
        // Provenance only; timestamps keep full paths out of the export.
        var provenance = "> Report generated: \(Self.exportStamp(report.generatedAt))"
        if let snapshot = cliProxy.snapshot {
            provenance += " · Quotas fetched: \(Self.exportStamp(snapshot.fetchedAt))"
        }
        var lines = text.components(separatedBy: "\n")
        if lines.count > 2 {
            lines.insert(contentsOf: [provenance, ""], at: 2)
            text = lines.joined(separator: "\n")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.show(L10n.s("Usage report copied"))
    }

    private static func exportStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private var trimmedKey: String {
        managementKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func connectCLIProxy() {
        guard previewReport == nil else { return }
        let key = managementKeyDraft
        let target = urlDraft
        Task {
            let ok = await cliProxy.connect(baseURL: target, managementKey: key)
            if ok {
                managementKeyDraft = ""
                model.show(L10n.s("Connected to CLIProxyAPI"))
            }
        }
    }

    @MainActor
    private func reload(window targetWindow: UsageWindow) async {
        isLoading = true
        let workspace = await DroppyWorkspaceUsage.liveSnapshot(window: targetWindow, notes: notesProvider())
        let fresh = await UsageReader.shared.report(window: targetWindow, workspace: workspace)
        guard !Task.isCancelled, targetWindow == window else { return }
        report = fresh
        isLoading = false
    }
}

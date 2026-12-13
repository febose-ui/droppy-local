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
    @EnvironmentObject var model: SettingsModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.snapshotNow) var snapshotNow
    @ObservedObject var cliProxy: CLIProxyStore
    @State var window: UsageWindow
    @State var report: UsageReport
    @State var isLoading: Bool
    @State var showAllModels = false
    @State var showAllProjects = false
    @State var managementKeyDraft = ""
    @State var urlDraft: String
    let previewReport: UsageReport?
    let notesProvider: @MainActor () -> [IslandNote]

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

    var accountLimitsSection: some View {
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
                    quotaStatusCard(now: snapshotNow ?? context.date)
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    accountsContent(now: snapshotNow ?? context.date)
                }
                connectedFooter(cliProxy.snapshot)
            }
        }
    }

    var connectCard: some View {
        SCard {
            SRow(title: L10n.s("Proxy address"), help: L10n.s("Default CLIProxyAPI address on this Mac.")) {
                TextField(CLIProxySettings.defaultBaseURL, text: $urlDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220, height: 24)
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
                        .frame(width: 190, height: 24)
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
    func quotaStatusCard(now: Date) -> some View {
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

    var fetchProgress: Double {
        let total = max(cliProxy.totalFetchCount, cliProxy.completedFetchCount)
        guard total > 0 else { return 0 }
        return min(1, Double(cliProxy.completedFetchCount) / Double(total))
    }

    func quotaStatusGlyph(now: Date) -> some View {
        let tint = quotaStatusTint(now: now)
        return ZStack {
            RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous)
                .fill(tint.opacity(DroppyUI.Opacity.a14))
                .frame(width: 24, height: 24)
            if cliProxy.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: quotaStatusSymbol(now: now))
                    .font(DroppyUI.systemFont(.s11, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .accessibilityHidden(true)
    }

    func quotaStatusSymbol(now: Date) -> String {
        if cliProxy.isQuotaRefreshCoolingDown { return "clock.fill" }
        if cliProxy.errorMessage != nil, cliProxy.snapshot == nil { return "exclamationmark.triangle.fill" }
        if let snap = cliProxy.snapshot, isStale(snap, now: now) { return "exclamationmark.triangle.fill" }
        return "gauge.with.dots.needle.bottom.50percent"
    }

    func quotaStatusTint(now: Date) -> Color {
        if cliProxy.isLoading { return DroppyUI.Palette.usageSky }
        if cliProxy.isQuotaRefreshCoolingDown { return DroppyUI.caution }
        if cliProxy.errorMessage != nil { return DroppyUI.danger }
        if let snap = cliProxy.snapshot, isStale(snap, now: now) { return DroppyUI.caution }
        return SettingsMetrics.secondary
    }

    @ViewBuilder
    func quotaStatusHeadline(now: Date) -> some View {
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
    func quotaStatusDetail() -> some View {
        if !cliProxy.isLoading, let error = cliProxy.errorMessage {
            Text(error)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.Palette.errorText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    func quotaSnapshotStatus(_ snap: CLIProxySnapshot, now: Date) -> some View {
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

    func isStale(_ snap: CLIProxySnapshot, now: Date) -> Bool {
        now.timeIntervalSince(snap.fetchedAt) >= Self.quotaStaleAfter
    }

    var quotaLoadingText: String {
        let total = max(cliProxy.totalFetchCount, cliProxy.completedFetchCount)
        guard total > 0 else { return L10n.s("Reading account limits from CLIProxyAPI…") }
        return L10n.f("Fetching quotas · %lld of %lld", cliProxy.completedFetchCount, total)
    }

    func cooldownText(now: Date) -> String {
        let seconds = max(0, cliProxy.retryAfter?.timeIntervalSince(now) ?? 0)
        return L10n.f("Cooling down · try again in %@", CLIProxyError.retryAfterLabel(seconds))
    }

    /// A cooling 429 or an in-flight sweep disables the control; the store also
    /// refuses the press, so this is only the visible half of the rule.
    var canRefreshQuotas: Bool {
        previewReport == nil && !cliProxy.isLoading && !cliProxy.isQuotaRefreshCoolingDown
    }

    /// The single quota fetch entry point in this pane. Both the status card's
    /// button and the zero-account state call it; nothing else does.
    func refreshQuotas() {
        guard canRefreshQuotas else { return }
        Task { await cliProxy.refreshIfConfigured(force: true) }
    }

    func refreshQuotasButton(now: Date) -> some View {
        let coolingDown = cliProxy.isQuotaRefreshCoolingDown
        return Button {
            refreshQuotas()
        } label: {
            HStack(spacing: 5) {
                if cliProxy.isLoading {
                    ProgressView().controlSize(.mini)
                } else if coolingDown {
                    Image(systemName: "clock.fill")
                        .font(DroppyUI.systemFont(.s10, weight: .semibold))
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(DroppyUI.systemFont(.s11, weight: .semibold))
                }
                Text(L10n.s("Refresh quotas"))
                    .font(DroppyUI.systemFont(.s12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canRefreshQuotas)
        .opacity(coolingDown && !cliProxy.isLoading ? 0.55 : 1)
        .help(L10n.s("Fetches account quotas from CLIProxyAPI now."))
        .accessibilityLabel(L10n.s("Refresh quotas"))
        .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
        .accessibilityValue(Text(coolingDown ? cooldownText(now: now) : ""))
    }

}

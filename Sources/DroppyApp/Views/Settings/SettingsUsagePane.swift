import AppKit
import SwiftUI

/// Consolidated local usage dashboard inside Settings: manually fetched
/// CLIProxyAPI quota limits, AI token consumption, agent laps, and Droppy workspace totals.
struct SettingsUsagePane: View {
    @EnvironmentObject private var model: SettingsModel
    @ObservedObject private var cliProxy: CLIProxyStore
    @State private var window: UsageWindow = .sevenDays
    @State private var report: UsageReport
    @State private var isLoading: Bool
    @State private var showAllModels = false
    @State private var showAllProjects = false
    @State private var managementKeyDraft = ""
    @State private var urlDraft: String
    private let previewReport: UsageReport?

    @MainActor
    init(
        store: DroppyStore? = nil,
        cliProxy: CLIProxyStore? = nil,
        previewReport: UsageReport? = nil
    ) {
        let resolvedProxy = cliProxy ?? .shared
        self.previewReport = previewReport
        self.cliProxy = resolvedProxy
        self.notesProvider = { store?.notes ?? [] }
        _report = State(initialValue: previewReport ?? .empty(window: .sevenDays))
        _isLoading = State(initialValue: previewReport == nil)
        _urlDraft = State(initialValue: resolvedProxy.baseURL)
    }

    private let notesProvider: @MainActor () -> [IslandNote]

    var body: some View {
        SPage {
            SHero(route: .usage, subtitle: L10n.s("Account limits, tokens, and local activity on this Mac"))

            toolbarRow

            accountLimitsSection
            overviewSection
            agentsSection
            modelsSection
            projectsSection
            workspaceSection
            footnote
        }
        .onAppear {
            guard previewReport == nil else { return }
            // Never auto-fetch CLIProxyAPI on open — only check Keychain status.
            cliProxy.syncKeyStatus()
        }
        .task(id: window) {
            guard previewReport == nil else { return }
            await reload(window: window)
        }
    }

    // MARK: - Controls

    private var toolbarRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Picker(L10n.s("Time range"), selection: $window) {
                    ForEach(UsageWindow.allCases) { option in
                        Text(L10n.s(option.rawValue)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

                Spacer(minLength: 8)

                Button {
                    guard previewReport == nil else { return }
                    Task { await reload(window: window) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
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

                Button {
                    copyReport()
                } label: {
                    Label(L10n.s("Copy report"), systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L10n.s("Copy a Markdown summary without local file paths"))
            }

            reportStatusLine
        }
        .padding(.bottom, 20)
    }

    /// The local report's own freshness. It updates only when `reload` runs;
    /// quotas keep their separate "Fetched…" line under Account limits.
    private var reportStatusLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .accessibilityHidden(true)

            if previewReport != nil {
                Text(L10n.s("Preview report · sample data"))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.tertiary)
            } else if isLoading {
                ProgressView()
                    .controlSize(.mini)
                Text(L10n.s("Updating local report…"))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(L10n.f("Report updated %@ ago · local only",
                                Self.compactAge(since: report.generatedAt, now: context.date)))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .combine)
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
                quotaStatusCard

                if let error = cliProxy.errorMessage {
                    quotaErrorCard(error)
                }

                if let snap = cliProxy.snapshot {
                    SCard {
                        if snap.accounts.isEmpty {
                            emptyRow(
                                L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."),
                                detail: L10n.s("Add an account in CLIProxyAPI, then refresh quotas.")
                            )
                        } else {
                            ForEach(IslandUsageView.sortedAccounts(snap.accounts)) { account in
                                accountRow(
                                    account,
                                    referenceDate: snap.fetchedAt,
                                    isUpdating: cliProxy.loadingAccountIDs.contains(account.id)
                                )
                            }
                        }
                    }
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
                        .onSubmit { connectCLIProxy() }
                    Button(L10n.s("Connect & fetch quotas")) { connectCLIProxy() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(cliProxy.isLoading || managementKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let error = cliProxy.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: "#FBBF24"))
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .overlay(alignment: .top) { SRowSeparator() }
            }
        }
    }

    /// The cached snapshot's age plus the one control that fetches quotas.
    /// Nothing here starts a request on appear, on a route change or on a timer;
    /// the age line only tells the owner when pressing Refresh quotas is worth it.
    private var quotaStatusCard: some View {
        SCard {
            TimelineView(.periodic(from: .now, by: cliProxy.isQuotaRefreshCoolingDown ? 1 : 60)) { context in
                HStack(spacing: 10) {
                    Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .frame(width: 15)
                        .accessibilityHidden(true)

                    quotaStatusText(now: context.date)

                    Spacer(minLength: 8)

                    refreshQuotasButton
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
        }
    }

    @ViewBuilder
    private func quotaStatusText(now: Date) -> some View {
        if cliProxy.isLoading {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(quotaLoadingText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
            }
        } else if let snap = cliProxy.snapshot {
            quotaSnapshotStatus(snap, now: now)
        } else {
            Text(L10n.s("Quotas haven’t been fetched yet. Use Refresh quotas when you want them."))
                .font(.system(size: 12))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func quotaSnapshotStatus(_ snap: CLIProxySnapshot, now: Date) -> some View {
        let stale = now.timeIntervalSince(snap.fetchedAt) >= Self.quotaStaleAfter
        let age = Self.compactAge(since: snap.fetchedAt, now: now)
        return Text(stale
                    ? L10n.f("Stale · fetched %@ ago · quotas update only when you ask", age)
                    : L10n.f("Fetched %@ ago · quotas update only when you ask", age))
            .font(.system(size: 12, weight: stale ? .medium : .regular))
            .foregroundStyle(stale ? Color(hex: "#FBBF24") : SettingsMetrics.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var quotaLoadingText: String {
        let total = max(cliProxy.totalFetchCount, cliProxy.completedFetchCount)
        guard total > 0 else { return L10n.s("Reading account limits from CLIProxyAPI…") }
        return L10n.f("Fetching quotas · %lld of %lld", cliProxy.completedFetchCount, total)
    }

    private var refreshQuotasButton: some View {
        // The quota card's timeline re-renders this while a 429 cooldown is
        // active, so the date alone re-enables the control. No request runs.
        let coolingDown = cliProxy.isQuotaRefreshCoolingDown
        return Button {
            guard previewReport == nil else { return }
            Task { await cliProxy.refreshIfConfigured(force: true) }
        } label: {
            HStack(spacing: 5) {
                if cliProxy.isLoading {
                    ProgressView().controlSize(.mini)
                } else if coolingDown {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 10, weight: .semibold))
                } else {
                    Image(systemName: "arrow.clockwise")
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
        .disabled(cliProxy.isLoading || coolingDown || previewReport != nil)
        .opacity(coolingDown && !cliProxy.isLoading ? 0.55 : 1)
        .help(L10n.s("Fetches account quotas from CLIProxyAPI now."))
        .accessibilityLabel(L10n.s("Refresh quotas"))
        .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
    }

    /// The store's last fetch error. Disconnect stays in the footer only, so a
    /// cached snapshot never shows two identical controls.
    private func quotaErrorCard(_ error: String) -> some View {
        SCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: "#FBBF24"))
                    .accessibilityHidden(true)
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func connectedFooter(_ snapshot: CLIProxySnapshot?) -> some View {
        let label: String
        if let snapshot, !snapshot.accounts.isEmpty {
            label = L10n.f("Connected · %lld account(s)", snapshot.accounts.count)
        } else {
            label = L10n.s("Connected")
        }
        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(SettingsMetrics.tertiary)
            Spacer()
            Button(L10n.s("Disconnect")) {
                managementKeyDraft = ""
                cliProxy.disconnect()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(SettingsMetrics.secondary)
            .fixedSize()
        }
        .padding(.horizontal, 10)
    }

    private func accountRow(_ account: CLIProxyAccountLimit, referenceDate: Date, isUpdating: Bool = false) -> some View {
        let lowest = account.windows.map(\.remainingFraction).min()
        let accent = IslandUsageView.providerAccent(account.provider)
        let detail = accountStatusDetail(account)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    AgentToolTile(tool: account.provider, size: 28)
                    Circle()
                        .fill(statusColor(for: account.status))
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(SettingsMetrics.card, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(account.displayName)
                        if let plan = account.plan, !plan.isEmpty {
                            Text(plan.uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.4)
                                .foregroundStyle(accent)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 150, alignment: .leading)
                                .help(plan)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.16), in: Capsule())
                        }
                    }
                    Text(account.provider)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .help(account.provider)
                }

                Spacer()

                if isUpdating {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(L10n.s("Syncing"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(hex: "#64D2FF"))
                    }
                    .fixedSize()
                } else if let badge = statusLabel(for: account.status) {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusColor(for: account.status))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusColor(for: account.status).opacity(0.14), in: Capsule())
                        .fixedSize()
                } else if let lowest {
                    lowestQuotaBadge(lowest)
                }
            }

            if let detail {
                accountStatusLine(text: detail.text, symbol: detail.symbol, tint: detail.tint)
            }

            if account.windows.isEmpty {
                if isUpdating {
                    Text(L10n.s("Loading quota…"))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                } else if let error = account.quotaError {
                    accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: Color(hex: "#FBBF24"))
                } else if detail == nil {
                    Text(L10n.s("No quota windows reported for this account."))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            } else {
                LazyVGrid(
                    columns: account.windows.count == 1
                        ? [GridItem(.flexible())]
                        : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(account.windows) { win in
                        quotaBarTile(win, now: referenceDate)
                    }
                }
                if let error = account.quotaError {
                    accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: Color(hex: "#FBBF24"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    private func lowestQuotaBadge(_ fraction: Double) -> some View {
        let pct = Int((max(0, min(1, fraction)) * 100).rounded())
        let tint = quotaBarColor(remainingFraction: fraction)
        return HStack(spacing: 4) {
            if fraction <= 0.15 {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .accessibilityHidden(true)
            }
            Text(L10n.f("%lld%% left", pct))
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
        .fixedSize()
    }

    private func accountStatusDetail(_ account: CLIProxyAccountLimit) -> (text: String, symbol: String, tint: Color)? {
        switch account.status {
        case .active:
            return nil
        case .coolingDown(let message):
            return (
                trimmed(message) ?? L10n.s("This account is cooling down before its quota resets."),
                "clock.fill",
                Color(hex: "#FBBF24")
            )
        case .disabled:
            return (
                L10n.s("This account is disabled in CLIProxyAPI."),
                "pause.circle.fill",
                Color(hex: "#8E8E93")
            )
        case .unavailable(let message):
            return (
                trimmed(message) ?? L10n.s("CLIProxyAPI can’t use this account right now."),
                "exclamationmark.triangle.fill",
                Color(hex: "#FF6B6B")
            )
        }
    }

    private func trimmed(_ message: String?) -> String? {
        guard let value = message?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func accountStatusLine(text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(tint.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func quotaBarTile(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let tint = quotaBarColor(remainingFraction: win.remainingFraction)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(win.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                    .help(win.label)
                Spacer(minLength: 4)
                if let countdown = win.resetCountdown(now: now) {
                    Text(L10n.f("Resets in %@", countdown))
                        .font(.system(size: 10.5, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            Text("\(win.remainingPercent)%")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(win.remainingFraction <= 0.25 ? tint : Color.white)
            CleanProgressBar(fraction: win.remainingFraction, tint: tint, height: 5, trackOpacity: 0.12)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

    // MARK: - Sections

    private var overviewSection: some View {
        SSection(title: L10n.s("Overview")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                metricCard(
                    title: L10n.s("Total tokens"),
                    value: report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total),
                    detail: L10n.f("In %@ · Cache %@ · Out %@",
                                   UsageFormatting.compact(report.tokens.input),
                                   UsageFormatting.compact(report.tokens.cachedRead + report.tokens.cacheWrite),
                                   UsageFormatting.compact(report.tokens.output)),
                    symbol: "waveform.path.ecg",
                    accent: Color(hex: "#38BDF8")
                )

                metricCard(
                    title: L10n.s("Agent time"),
                    value: L10n.f("%lld min", Int(report.summary.agentMinutes.rounded())),
                    detail: L10n.f("%lld sessions", report.summary.sessions),
                    symbol: "sparkles",
                    accent: Color(hex: "#34D399")
                )

                metricCard(
                    title: L10n.s("Hands on"),
                    value: report.summary.handsOnText,
                    detail: report.summary.leverage.map { L10n.f("Leverage %.1f×", $0) }
                        ?? L10n.s("Measured only on hooked sessions"),
                    symbol: "hand.raised.fill",
                    accent: Color(hex: "#FBBF24")
                )

                metricCard(
                    title: L10n.s("Shipped"),
                    value: L10n.f("%lld commits", report.summary.commits),
                    detail: L10n.f("%lld step-ins", report.summary.stepIns),
                    symbol: "arrow.triangle.branch",
                    accent: Color(hex: "#A78BFA")
                )
            }
        }
    }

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
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                    Button(L10n.s("Manage")) { model.go(.liveActivities) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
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
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                }

                SRow(
                    title: L10n.s("Notes"),
                    subtitle: L10n.f("%lld in window · %lld open · %lld important",
                                     ws.noteCount, ws.openNotes, ws.importantNotes),
                    symbol: "note.text"
                ) {
                    Button(L10n.s("Show")) { model.openIsland(.notes) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                }

                SRow(
                    title: L10n.s("Drop Recipes & folders"),
                    subtitle: L10n.f("%lld batches · %lld files processed · %lld tracked folders",
                                     ws.recipeBatches, ws.recipeItemsProcessed, ws.trackedFolderCount),
                    symbol: "tray.and.arrow.down.fill"
                ) {
                    Button(L10n.s("Open")) { model.go(.converter) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                }
            }
        }
    }

    private var footnote: some View {
        Text(L10n.s("Read locally from CLIProxyAPI, Claude Code, Codex, T3 Code logs, and Droppy storage on this Mac."))
            .font(.system(size: 11))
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
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                Spacer()
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22, height: 22)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    }

    private func bucketRow(_ bucket: UsageBucket, symbol: String, showBreakdown: Bool) -> some View {
        let sessionWord = bucket.sessions == 1 ? L10n.s("1 session") : L10n.f("%lld sessions", bucket.sessions)
        var parts: [String] = []
        if let sub = bucket.subtitle, !sub.isEmpty { parts.append(sub) }
        if bucket.sessions > 0 { parts.append(sessionWord) }
        if bucket.agentMinutes >= 0.5 { parts.append(L10n.f("%lld min", Int(bucket.agentMinutes.rounded()))) }
        if bucket.commits > 0 { parts.append(L10n.f("%lld commits", bucket.commits)) }

        return SRow(
            title: bucket.name,
            subtitle: parts.isEmpty ? nil : parts.joined(separator: " · "),
            symbol: symbol,
            height: 54
        ) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(bucket.tokens.isEmpty ? "—" : L10n.f("%@ tok", UsageFormatting.compact(bucket.tokens.total)))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                if showBreakdown && !bucket.tokens.isEmpty {
                    Text(L10n.f("in %@ · cache %@ · out %@",
                                UsageFormatting.compact(bucket.tokens.input),
                                UsageFormatting.compact(bucket.tokens.cachedRead + bucket.tokens.cacheWrite),
                                UsageFormatting.compact(bucket.tokens.output)))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            }
        }
    }

    private func emptyRow(_ message: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(SettingsMetrics.secondary)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private func expandRow(showingAll: Bool, total: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(showingAll ? L10n.s("Show fewer") : L10n.f("Show all (%lld)", total))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(hex: "#5B8DF6"))
                Spacer()
                Image(systemName: showingAll ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SettingsMetrics.tertiary)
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
        case .active: Color(hex: "#34D399")
        case .coolingDown: Color(hex: "#FBBF24")
        case .disabled: Color(hex: "#8E8E93")
        case .unavailable: Color(hex: "#FF6B6B")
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
        if remainingFraction >= 0.50 { return Color(hex: "#34D399") }
        if remainingFraction >= 0.20 { return Color(hex: "#FBBF24") }
        return Color(hex: "#FF6B6B")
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

    private func connectCLIProxy() {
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

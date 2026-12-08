import AppKit
import SwiftUI

/// Consolidated local usage dashboard inside Settings: live CLIProxyAPI
/// account quota limits, AI token consumption, agent laps, and Droppy workspace totals.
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
        .task(id: window) {
            guard previewReport == nil else { return }
            async let refreshReport: Void = reload(window: window)
            async let refreshProxy: Void = cliProxy.refreshIfConfigured()
            _ = await (refreshReport, refreshProxy)
        }
    }

    // MARK: - Controls

    private var toolbarRow: some View {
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

            if isLoading || cliProxy.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                guard previewReport == nil else { return }
                Task {
                    async let refreshReport: Void = reload(window: window)
                    async let refreshProxy: Void = cliProxy.refreshIfConfigured()
                    _ = await (refreshReport, refreshProxy)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(DroppyUI.font(12, .semibold))
                    .frame(width: 28, height: 26)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isLoading || cliProxy.isLoading || previewReport != nil)
            .help(L10n.s("Refresh usage"))
            .accessibilityLabel(L10n.s("Refresh usage"))

            Button {
                let text = UsageFormatting.markdown(report, accountLimits: cliProxy.snapshot)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                model.show(L10n.s("Usage report copied"))
            } label: {
                Label(L10n.s("Copy report"), systemImage: "doc.on.doc")
                    .font(DroppyUI.font(12, .medium))
                    .padding(.horizontal, DroppyUI.Space.m)
                    .frame(height: 26)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L10n.s("Copy a Markdown summary without local file paths"))
        }
        .padding(.bottom, DroppyUI.Space.xl)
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
                SCard {
                    SRow(title: L10n.s("Proxy address"), help: L10n.s("Default CLIProxyAPI address on this Mac.")) {
                        TextField(CLIProxySettings.defaultBaseURL, text: $urlDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                    }
                    SRow(
                        title: L10n.s("Management key"),
                        subtitle: L10n.s("Stored only in this Mac’s Keychain (local.febose.droppy.cliproxy)."),
                        height: 54
                    ) {
                        HStack(spacing: 8) {
                            SecureField(L10n.s("Paste management key"), text: $managementKeyDraft)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 190)
                                .onSubmit { connectCLIProxy() }
                            Button(L10n.s("Connect")) { connectCLIProxy() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(cliProxy.isLoading || managementKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    if let error = cliProxy.errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(DroppyUI.font(11))
                                .foregroundStyle(Color(hex: "#FBBF24"))
                            Text(error)
                                .font(DroppyUI.font(11))
                                .foregroundStyle(SettingsMetrics.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DroppyUI.Space.l)
                        .padding(.vertical, DroppyUI.Space.m)
                        .overlay(alignment: .top) { SRowSeparator() }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = cliProxy.errorMessage {
                        SCard {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Color(hex: "#FBBF24"))
                                Text(error)
                                    .font(DroppyUI.font(12))
                                    .foregroundStyle(SettingsMetrics.secondary)
                                Spacer()
                                Button(L10n.s("Disconnect")) {
                                    managementKeyDraft = ""
                                    cliProxy.disconnect()
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.font(11, .medium))
                                .foregroundStyle(Color(hex: "#FF6B6B"))
                            }
                            .padding(.horizontal, DroppyUI.Space.l)
                            .padding(.vertical, DroppyUI.Space.m)
                        }
                    }

                    if let snap = cliProxy.snapshot {
                        if snap.accounts.isEmpty {
                            SCard {
                                emptyRow(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                            }
                        } else {
                            SCard {
                                ForEach(snap.accounts) { account in
                                    accountRow(account, referenceDate: snap.fetchedAt)
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            Text(L10n.f("Connected · %lld account(s)", snap.accounts.count))
                                .font(DroppyUI.font(11))
                                .foregroundStyle(SettingsMetrics.tertiary)
                            Spacer()
                            Button(L10n.s("Disconnect")) {
                                managementKeyDraft = ""
                                cliProxy.disconnect()
                            }
                            .buttonStyle(.plain)
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                        }
                        .padding(.horizontal, DroppyUI.Space.m)
                    } else if cliProxy.isLoading {
                        SCard {
                            emptyRow(L10n.s("Reading account limits from CLIProxyAPI…"))
                        }
                    } else if cliProxy.errorMessage == nil {
                        SCard {
                            HStack {
                                Text(L10n.s("Key saved in Keychain. Tap Refresh to load account limits."))
                                    .font(DroppyUI.font(12))
                                    .foregroundStyle(SettingsMetrics.secondary)
                                Spacer()
                                Button(L10n.s("Disconnect")) {
                                    managementKeyDraft = ""
                                    cliProxy.disconnect()
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.font(11, .medium))
                                .foregroundStyle(SettingsMetrics.secondary)
                            }
                            .padding(.horizontal, DroppyUI.Space.l)
                            .padding(.vertical, DroppyUI.Space.ml)
                        }
                    }
                }
            }
        }
    }

    private func accountRow(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor(for: account.status))
                    .frame(width: 7, height: 7)
                Text(account.provider)
                    .font(DroppyUI.font(11, .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, DroppyUI.Space.xxs)
                    .background(SettingsMetrics.chip, in: Capsule())
                    .foregroundStyle(Color.white)
                Text(account.displayName)
                    .font(DroppyUI.font(13, .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                if let plan = account.plan {
                    Text(plan)
                        .font(DroppyUI.font(10, .medium))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .padding(.horizontal, DroppyUI.Space.s)
                        .padding(.vertical, DroppyUI.Space.xxs)
                        .background(SettingsMetrics.chip, in: Capsule())
                }
                Spacer()
                if let badge = statusLabel(for: account.status) {
                    Text(badge)
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(statusColor(for: account.status))
                }
            }

            if account.windows.isEmpty {
                HStack(spacing: 8) {
                    Text("—")
                        .font(DroppyUI.font(11, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                    Text(account.quotaUnavailableMessage)
                        .font(DroppyUI.font(11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            } else {
                ForEach(account.windows) { win in
                    quotaBarRow(win, now: referenceDate)
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.ml)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    private func quotaBarRow(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let tint = quotaBarColor(remainingFraction: win.remainingFraction)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(win.label)
                    .font(DroppyUI.font(11, .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                Spacer()
                if let countdown = win.resetCountdown(now: now) {
                    Text(L10n.f("Resets in %@", countdown))
                        .font(DroppyUI.font(10))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
                Text(L10n.f("%lld%% left", win.remainingPercent))
                    .font(DroppyUI.font(11, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(SettingsMetrics.chip)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * win.remainingFraction))
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Sections

    private var overviewSection: some View {
        SSection(title: L10n.s("Overview")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                metricCard(
                    title: L10n.s("Total tokens"),
                    value: UsageFormatting.compactTotalOrDash(report.tokens),
                    detail: report.tokens.isEmpty ? "—" : L10n.f("In %@ · Cache %@ · Out %@",
                                   UsageFormatting.compact(report.tokens.input),
                                   UsageFormatting.compact(report.tokens.cachedRead + report.tokens.cacheWrite),
                                   UsageFormatting.compact(report.tokens.output)),
                    accent: Color(hex: "#38BDF8")
                )

                metricCard(
                    title: L10n.s("Agent time"),
                    value: L10n.f("%lld min", Int(report.summary.agentMinutes.rounded())),
                    detail: L10n.f("%lld sessions", report.summary.sessions),
                    accent: Color(hex: "#34D399")
                )

                metricCard(
                    title: L10n.s("Hands on"),
                    value: report.summary.handsOnText,
                    detail: report.summary.leverage.map { L10n.f("Leverage %.1f×", $0) }
                        ?? L10n.s("Measured only on hooked sessions"),
                    accent: Color(hex: "#FBBF24")
                )

                metricCard(
                    title: L10n.s("Shipped"),
                    value: L10n.f("%lld commits", report.summary.commits),
                    detail: L10n.f("%lld step-ins", report.summary.stepIns),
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
                        .font(DroppyUI.font(11))
                        .foregroundStyle(SettingsMetrics.tertiary)
                    Button(L10n.s("Manage")) { model.go(.liveActivities) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.font(11, .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                }
                .padding(.leading, DroppyUI.Space.m)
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
                        .font(DroppyUI.font(12, .medium))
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
                        .font(DroppyUI.font(12, .medium))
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
                        .font(DroppyUI.font(12, .medium))
                        .foregroundStyle(Color(hex: "#5B8DF6"))
                }
            }
        }
    }

    private var footnote: some View {
        Text(L10n.s("Read locally from CLIProxyAPI, Claude Code, Codex, T3 Code logs, and Droppy storage on this Mac."))
            .font(DroppyUI.font(11))
            .foregroundStyle(SettingsMetrics.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.bottom, DroppyUI.Space.sm)
    }

    // MARK: - Building blocks

    private func metricCard(title: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(DroppyUI.font(11, .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
            }
            Text(value)
                .font(DroppyUI.font(21, .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.white)
            Text(detail)
                .font(DroppyUI.font(11))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DroppyUI.Space.l)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    .font(DroppyUI.font(12, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                if showBreakdown && !bucket.tokens.isEmpty {
                    Text(L10n.f("in %@ · cache %@ · out %@",
                                UsageFormatting.compact(bucket.tokens.input),
                                UsageFormatting.compact(bucket.tokens.cachedRead + bucket.tokens.cacheWrite),
                                UsageFormatting.compact(bucket.tokens.output)))
                        .font(DroppyUI.font(10))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            }
        }
    }

    private func emptyRow(_ message: String) -> some View {
        Text(message)
            .font(DroppyUI.font(12))
            .foregroundStyle(SettingsMetrics.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DroppyUI.Space.l)
            .padding(.vertical, DroppyUI.Space.l)
    }

    private func expandRow(showingAll: Bool, total: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(showingAll ? L10n.s("Show fewer") : L10n.f("Show all (%lld)", total))
                    .font(DroppyUI.font(12, .medium))
                    .foregroundStyle(Color(hex: "#5B8DF6"))
                Spacer()
                Image(systemName: showingAll ? "chevron.up" : "chevron.down")
                    .font(DroppyUI.font(10, .semibold))
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
            .padding(.horizontal, DroppyUI.Space.l)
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

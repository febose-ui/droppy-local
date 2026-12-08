import AppKit
import SwiftUI

/// Consolidated local usage dashboard inside Settings: AI token consumption,
/// agent session laps, model & project breakdowns, and Droppy workspace totals.
struct SettingsUsagePane: View {
    @EnvironmentObject private var model: SettingsModel
    @State private var window: UsageWindow = .sevenDays
    @State private var report: UsageReport
    @State private var isLoading: Bool
    @State private var showAllModels = false
    @State private var showAllProjects = false
    private let previewReport: UsageReport?
    private let notesProvider: @MainActor () -> [IslandNote]

    init(store: DroppyStore? = nil, previewReport: UsageReport? = nil) {
        self.previewReport = previewReport
        self.notesProvider = { store?.notes ?? [] }
        _report = State(initialValue: previewReport ?? .empty(window: .sevenDays))
        _isLoading = State(initialValue: previewReport == nil)
    }

    var body: some View {
        SPage {
            SHero(route: .usage, subtitle: L10n.s("Tokens, agent laps, and local activity on this Mac"))

            toolbarRow

            overviewSection
            agentsSection
            modelsSection
            projectsSection
            workspaceSection
            footnote
        }
        .task(id: window) {
            guard previewReport == nil else { return }
            await reload(window: window)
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

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                guard previewReport == nil else { return }
                Task { await reload(window: window) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 26)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isLoading || previewReport != nil)
            .help(L10n.s("Refresh usage"))
            .accessibilityLabel(L10n.s("Refresh usage"))

            Button {
                let text = report.markdownSummary
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                model.show(L10n.s("Usage report copied"))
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
        .padding(.bottom, 20)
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
        Text(L10n.s("Read locally from Claude Code, Codex, T3 Code logs, and Droppy storage on this Mac. Nothing leaves your device."))
            .font(.system(size: 11))
            .foregroundStyle(SettingsMetrics.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
    }

    // MARK: - Building blocks

    private func metricCard(title: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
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

    private func emptyRow(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(SettingsMetrics.secondary)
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

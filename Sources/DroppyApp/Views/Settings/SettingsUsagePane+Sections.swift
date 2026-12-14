import AppKit
import SwiftUI

extension SettingsUsagePane {
    // MARK: - Local activity header

    /// Separates the live quotas above from the local report below, and owns
    /// the range picker so it visibly scopes only this report.
    var localActivityHeader: some View {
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

    var refreshReportButton: some View {
        Button {
            guard previewReport == nil, !isLoading else { return }
            Task { await reload(window: window) }
        } label: {
            HStack(spacing: 5) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(DroppyUI.systemFont(.s11, weight: .semibold))
                }
                Text(L10n.s("Refresh report"))
                    .font(DroppyUI.systemFont(.s12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading || previewReport != nil)
        .help(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
        .accessibilityLabel(L10n.s("Refresh report"))
        .accessibilityHint(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
    }

    var copyReportButton: some View {
        Button {
            copyReport()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.doc")
                    .font(DroppyUI.systemFont(.s11, weight: .semibold))
                Text(L10n.s("Copy report"))
                    .font(DroppyUI.systemFont(.s12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L10n.s("Copy a Markdown summary without local file paths"))
        .accessibilityLabel(L10n.s("Copy report"))
        .accessibilityHint(L10n.s("Copy a Markdown summary without local file paths"))
    }

    /// The local report's own freshness. It updates only when `reload` runs;
    /// quotas keep their separate status card above.
    var reportStatusLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(DroppyUI.systemFont(.s10, weight: .medium))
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
                                Self.compactAge(since: report.generatedAt, now: snapshotNow ?? context.date)))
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

    var overviewSection: some View {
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

    var agentsSection: some View {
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

    var modelsSection: some View {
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

    var projectsSection: some View {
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

    var workspaceSection: some View {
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

    var footnote: some View {
        Text(L10n.s("Read locally from CLIProxyAPI, Claude Code, Codex, T3 Code logs, and Droppy storage on this Mac."))
            .font(DroppyUI.bodyFont())
            .foregroundStyle(SettingsMetrics.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
    }

}

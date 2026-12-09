import AppKit
import SwiftUI

extension SettingsUsagePane {
    var overviewSection: some View {
        SSection(title: L10n.s("Overview")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                metricCard(
                    title: L10n.s("Total tokens"),
                    value: UsageFormatting.compactTotalOrDash(report.tokens),
                    detail: report.tokens.isEmpty ? "—" : L10n.f("In %@ · Cache %@ · Out %@",
                                   UsageFormatting.compact(report.tokens.input),
                                   UsageFormatting.compact(report.tokens.cachedRead + report.tokens.cacheWrite),
                                   UsageFormatting.compact(report.tokens.output)),
                    accent: DroppyUI.Palette.usageSky
                )

                metricCard(
                    title: L10n.s("Agent time"),
                    value: L10n.f("%lld min", Int(report.summary.agentMinutes.rounded())),
                    detail: L10n.f("%lld sessions", report.summary.sessions),
                    accent: DroppyUI.success
                )

                metricCard(
                    title: L10n.s("Hands on"),
                    value: report.summary.handsOnText,
                    detail: report.summary.leverage.map { L10n.f("Leverage %.1f×", $0) }
                        ?? L10n.s("Measured only on hooked sessions"),
                    accent: DroppyUI.caution
                )

                metricCard(
                    title: L10n.s("Shipped"),
                    value: L10n.f("%lld commits", report.summary.commits),
                    detail: L10n.f("%lld step-ins", report.summary.stepIns),
                    accent: DroppyUI.Palette.integrationLavender
                )
            }
        }
    }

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
                }
                .padding(.leading, DroppyUI.Space.m)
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
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.bottom, DroppyUI.Space.sm)
    }
}

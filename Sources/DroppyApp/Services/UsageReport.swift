import Foundation

/// Time windows shown in Settings › Usage.
enum UsageWindow: String, CaseIterable, Identifiable, Sendable {
    case today = "Today"
    case sevenDays = "7 days"
    case thirtyDays = "30 days"
    case all = "All time"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .today: L10n.s("Today")
        case .sevenDays: L10n.s("7 days")
        case .thirtyDays: L10n.s("30 days")
        case .all: L10n.s("All time")
        }
    }

    func cutoff(relativeTo now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .today: calendar.startOfDay(for: now)
        case .sevenDays: now.addingTimeInterval(-7 * 86_400)
        case .thirtyDays: now.addingTimeInterval(-30 * 86_400)
        case .all: nil
        }
    }

    func lapSince(relativeTo now: Date, calendar: Calendar = .current) -> Date {
        cutoff(relativeTo: now, calendar: calendar) ?? Date(timeIntervalSince1970: 0)
    }
}

/// Token usage split by billing/cache role.
struct TokenCounts: Equatable, Sendable {
    var input: Int = 0
    var cachedRead: Int = 0
    var cacheWrite: Int = 0
    var output: Int = 0

    var total: Int {
        Self.saturatingAdd(
            Self.saturatingAdd(input, cachedRead),
            Self.saturatingAdd(cacheWrite, output)
        )
    }
    var isEmpty: Bool { total == 0 }

    private static func saturatingAdd(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        if !overflow { return sum }
        return b >= 0 ? Int.max : Int.min
    }

    static func + (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: saturatingAdd(lhs.input, rhs.input),
            cachedRead: saturatingAdd(lhs.cachedRead, rhs.cachedRead),
            cacheWrite: saturatingAdd(lhs.cacheWrite, rhs.cacheWrite),
            output: saturatingAdd(lhs.output, rhs.output)
        )
    }

    static func += (lhs: inout TokenCounts, rhs: TokenCounts) {
        lhs = lhs + rhs
    }
}

/// Grouped AI usage metrics (by agent, model, or project).
struct UsageBucket: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let subtitle: String?
    let tokens: TokenCounts
    let sessions: Int
    let agentMinutes: Double
    let commits: Int
}

/// Snapshot of local work stored in Droppy itself (not token-metered).
struct DroppyWorkspaceUsage: Equatable, Sendable {
    let clipCount: Int
    let pinnedClips: Int
    let imageClips: Int
    let fileClips: Int
    let clipTextBytes: Int
    let noteCount: Int
    let openNotes: Int
    let importantNotes: Int
    let recipeBatches: Int
    let recipeItemsProcessed: Int
    let trackedFolderCount: Int

    static let empty = DroppyWorkspaceUsage(
        clipCount: 0,
        pinnedClips: 0,
        imageClips: 0,
        fileClips: 0,
        clipTextBytes: 0,
        noteCount: 0,
        openNotes: 0,
        importantNotes: 0,
        recipeBatches: 0,
        recipeItemsProcessed: 0,
        trackedFolderCount: 0
    )

    @MainActor
    static func liveSnapshot(
        window: UsageWindow,
        notes allNotes: [IslandNote] = [],
        now: Date = Date()
    ) async -> DroppyWorkspaceUsage {
        await DropRecipeHistoryStore.shared.ensureLoaded()
        let cutoff = window.cutoff(relativeTo: now)

        let allClips = ClipboardService.shared.items
        let windowedClips = cutoff.map { cut in allClips.filter { $0.date >= cut } } ?? allClips
        let textBytes = windowedClips.reduce(0) { $0 + $1.text.utf8.count }

        let windowedNotes = cutoff.map { cut in allNotes.filter { $0.createdAt >= cut || ($0.completedAt ?? .distantPast) >= cut } } ?? allNotes

        let allBatches = DropRecipeHistoryStore.shared.batches
        let windowedBatches = cutoff.map { cut in allBatches.filter { $0.finishedAt >= cut } } ?? allBatches
        let processedItems = windowedBatches.reduce(0) { $0 + $1.reports.count }

        return DroppyWorkspaceUsage(
            clipCount: windowedClips.count,
            pinnedClips: allClips.filter(\.isPinned).count,
            imageClips: windowedClips.filter { $0.type == .images }.count,
            fileClips: windowedClips.filter { $0.type == .files }.count,
            clipTextBytes: textBytes,
            noteCount: windowedNotes.count,
            openNotes: allNotes.filter { !$0.isCompleted }.count,
            importantNotes: allNotes.filter { !$0.isCompleted && $0.isImportant }.count,
            recipeBatches: windowedBatches.count,
            recipeItemsProcessed: processedItems,
            trackedFolderCount: TrackedFolders.shared.watchedPaths.count
        )
    }
}

/// Complete usage report presented in Settings › Usage and exported to Markdown.
struct UsageReportPresentation: Equatable, Sendable {
    let modelPreview: [UsageBucket]
    let projectPreview: [UsageBucket]
    let modelOverflowCount: Int
    let projectOverflowCount: Int
    let compactTotalTokens: String

    static func make(tokens: TokenCounts, models: [UsageBucket], projects: [UsageBucket]) -> UsageReportPresentation {
        UsageReportPresentation(
            modelPreview: Array(models.prefix(6)),
            projectPreview: Array(projects.prefix(8)),
            modelOverflowCount: max(0, models.count - 6),
            projectOverflowCount: max(0, projects.count - 8),
            compactTotalTokens: UsageFormatting.compactTotalOrDash(tokens)
        )
    }
}

struct UsageReport: Equatable, Sendable {
    let window: UsageWindow
    let generatedAt: Date
    let summary: AgentStatsSummary
    let tokens: TokenCounts
    let byAgent: [UsageBucket]
    let byModel: [UsageBucket]
    let byProject: [UsageBucket]
    let workspace: DroppyWorkspaceUsage
    let hiddenFolderCount: Int
    let presentation: UsageReportPresentation

    var markdownSummary: String {
        UsageFormatting.markdown(self)
    }

    static func empty(window: UsageWindow = .sevenDays, now: Date = Date()) -> UsageReport {
        UsageReport(
            window: window,
            generatedAt: now,
            summary: .empty,
            tokens: TokenCounts(),
            byAgent: [],
            byModel: [],
            byProject: [],
            workspace: .empty,
            hiddenFolderCount: 0,
            presentation: .make(tokens: TokenCounts(), models: [], projects: [])
        )
    }
}

enum UsageFormatting {
    static func compactTotalOrDash(_ counts: TokenCounts) -> String {
        counts.isEmpty ? "—" : compact(counts.total)
    }

    static func compact(_ count: Int) -> String {
        let sign = count < 0 ? "-" : ""
        let absCount = abs(count)
        if absCount < 1_000 {
            return "\(sign)\(absCount)"
        }
        if absCount < 999_950 {
            return sign + formatUnit(Double(absCount) / 1_000, suffix: "K")
        }
        if absCount < 999_950_000 {
            return sign + formatUnit(Double(absCount) / 1_000_000, suffix: "M")
        }
        return sign + formatUnit(Double(absCount) / 1_000_000_000, suffix: "B")
    }

    private static func formatUnit(_ value: Double, suffix: String) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded.truncatingRemainder(dividingBy: 1)) < 0.05 {
            return "\(Int(rounded))\(suffix)"
        }
        return String(format: "%.1f%@", locale: Locale(identifier: "en_US_POSIX"), rounded, suffix)
    }

    static func minutes(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0 min" }
        let clamped = min(value, Double(Int32.max - 1))
        let rounded = Int(clamped.rounded())
        if rounded >= 120 {
            let hours = rounded / 60
            let mins = rounded % 60
            return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
        }
        return "\(rounded) min"
    }

    static func markdown(_ report: UsageReport, accountLimits: CLIProxySnapshot? = nil) -> String {
        var lines: [String] = []
        lines.append("# Droppy Usage (\(report.window.rawValue))")
        lines.append("")
        lines.append("## AI Overview")
        lines.append("- Total tokens: \(compact(report.tokens.total)) (input \(compact(report.tokens.input)), cache read \(compact(report.tokens.cachedRead)), cache write \(compact(report.tokens.cacheWrite)), output \(compact(report.tokens.output)))")
        lines.append("- Sessions: \(report.summary.sessions) · Agent time: \(minutes(report.summary.agentMinutes)) · Hands on: \(report.summary.handsOnText) · Leverage: \(report.summary.leverage.map { String(format: "%.1fx", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "—")")
        lines.append("- Step-ins: \(report.summary.stepIns) · Commits: \(report.summary.commits)")

        if !report.byAgent.isEmpty {
            lines.append("")
            lines.append("## By Agent")
            for bucket in report.byAgent {
                lines.append("- \(bucket.name): \(compact(bucket.tokens.total)) tokens · \(bucket.sessions) sessions · \(minutes(bucket.agentMinutes)) · \(bucket.commits) commits")
            }
        }

        if !report.byModel.isEmpty {
            lines.append("")
            lines.append("## By Model")
            for bucket in report.byModel.prefix(12) {
                lines.append("- \(bucket.name): \(compact(bucket.tokens.total)) tokens (in \(compact(bucket.tokens.input)), cache \(compact(bucket.tokens.cachedRead)), out \(compact(bucket.tokens.output)))")
            }
        }

        if !report.byProject.isEmpty {
            lines.append("")
            lines.append("## By Project")
            for bucket in report.byProject.prefix(12) {
                lines.append("- \(bucket.name): \(compact(bucket.tokens.total)) tokens · \(bucket.sessions) sessions · \(minutes(bucket.agentMinutes))")
            }
        }

        if let accountLimits, !accountLimits.accounts.isEmpty {
            lines.append("")
            lines.append("## Account Limits")
            for account in accountLimits.accounts {
                if account.windows.isEmpty {
                    lines.append("- \(account.provider) (\(account.displayNameForDisplay)): no quota windows")
                } else {
                    let parts = account.windows.map { win in
                        let base = "\(win.label) \(win.remainingPercent)% left"
                        if let reset = win.resetCountdown(now: accountLimits.fetchedAt) {
                            return "\(base) (resets \(reset))"
                        }
                        return base
                    }.joined(separator: ", ")
                    lines.append("- \(account.provider) (\(account.displayNameForDisplay)): \(parts)")
                }
            }
        }

        lines.append("")
        lines.append("## Droppy Workspace")
        lines.append("- Clips: \(report.workspace.clipCount) (\(report.workspace.pinnedClips) pinned, \(report.workspace.imageClips) images, \(report.workspace.fileClips) files)")
        lines.append("- Notes: \(report.workspace.noteCount) created/updated (\(report.workspace.openNotes) open, \(report.workspace.importantNotes) important)")
        lines.append("- Drop Recipes: \(report.workspace.recipeBatches) batches · \(report.workspace.recipeItemsProcessed) files processed · \(report.workspace.trackedFolderCount) tracked folders")
        return SecretRedactor.redact(lines.joined(separator: "\n"))
    }
}

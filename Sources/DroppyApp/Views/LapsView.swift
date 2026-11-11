import AppKit
import SwiftUI

/// Laps, Aria-style: every session becomes a lap with nothing to start. A
/// card per piece of work with one lane per agent, amber marks where you
/// stepped in and green where it shipped; honest numbers (missing stays
/// missing); trim, split and hide; share as Stats only, Summary or Replay,
/// always masked. All of it stays on this Mac.
struct LapsView: View {
    enum Range: String, CaseIterable, Identifiable {
        case today = "Today", week = "7 days", month = "30 days"
        var id: String { rawValue }
        func start(_ now: Date) -> Date {
            let today = Calendar.current.startOfDay(for: now)
            switch self {
            case .today: return today
            case .week: return today.addingTimeInterval(-6 * 86_400)
            case .month: return today.addingTimeInterval(-29 * 86_400)
            }
        }
    }

    let now: Date
    @ObservedObject private var hub = AgentHub.shared
    @State private var range: Range = .today
    @State private var cards: [LapCard] = []
    @State private var edits = LapEdits.load()
    @State private var showHidden = false
    @State private var selected: String? = LapsView.previewSharing
    @State private var copied: String?
    @State private var rework: [String: Double] = [:]
    @State private var loaded = false
    /// Fixed laps for snapshots, which can't wait for the logs.
    static var preview: [Lap] = []
    /// A card id to show with its share panel open, for snapshots.
    static var previewSharing: String?

    var body: some View {
        let visible = LapBoard.apply(edits, to: cards, showHidden: showHidden)
        let hiddenCount = LapBoard.apply(edits, to: cards, showHidden: true).count - LapBoard.apply(edits, to: cards).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Range.allCases) { option in
                    Button { withAnimation(.snappy(duration: 0.2)) { range = option } } label: {
                        CapsText(option.rawValue, tint: range == option ? .white : .white.opacity(0.4), size: 9.5)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(range == option ? Color.white.opacity(0.1) : .clear, in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                }
                Spacer(minLength: 0)
                CapsText("Capturing \u{00B7} logs + git", tint: .white.opacity(0.3), size: 8.5)
                    .help("Claude Code and Codex session logs, the hook's approvals, and git")
            }
            totals(visible)
            if visible.isEmpty {
                empty
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(visible) { card in
                            LapCardView(card: card, isSelected: selected == card.id, isHidden: edits.hidden.contains(card.id),
                                        rework: rework[card.id], reworkPending: now.timeIntervalSince(card.endedAt) < ReworkReader.window,
                                        onSelect: { withAnimation(.snappy(duration: 0.2)) { selected = selected == card.id ? nil : card.id } },
                                        onEdit: { change in withAnimation(.snappy(duration: 0.2)) { change(&edits); edits.save() } },
                                        onShare: { level in share(card, level) },
                                        startSharing: Self.previewSharing == card.id)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                CapsText("Private \u{00B7} masked when shared \u{00B7} on this Mac", tint: .white.opacity(0.28), size: 8.5)
                Spacer(minLength: 0)
                if let copied {
                    CapsText(copied, tint: Color(hex: "#5FD49A"), size: 9).transition(.opacity)
                }
                if hiddenCount > 0 || showHidden {
                    Button { withAnimation { showHidden.toggle() } } label: {
                        CapsText(showHidden ? "Hide hidden" : "\(hiddenCount) hidden", tint: .white.opacity(0.45), size: 9)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: range) { await reload() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await reload()
            }
        }
    }

    private func totals(_ cards: [LapCard]) -> some View {
        let agent = Int((cards.map(\.agentSeconds).reduce(0, +) / 60).rounded())
        let known = cards.compactMap(\.handsOnSeconds)
        let handsOn: Int? = known.isEmpty ? nil : Int((known.reduce(0, +) / 60).rounded())
        let leverage = handsOn.flatMap { $0 > 0 ? Double(agent) / Double($0) : nil }
        return HStack(alignment: .top, spacing: 0) {
            stat("\(agent)", "agent min")
            stat(handsOn.map(String.init) ?? "\u{2014}", "hands-on min", tag: "Private")
                .help(handsOn == nil ? "Only approvals through bin/agent-hook measure hands-on time" : "Time you spent on approvals")
            stat(leverage.map { $0 >= 10 ? "\(Int($0.rounded()))\u{00D7}" : String(format: "%.1f\u{00D7}", $0) } ?? "\u{2014}", "leverage")
                .help("Agent minutes for each hands-on minute; missing when hands-on time is")
            stat("\(cards.map(\.stepIns).reduce(0, +))", "step-ins")
            stat("\(cards.flatMap(\.commits).count)", "commits")
        }
    }

    private func stat(_ value: String, _ label: String, tag: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 20, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(value == "\u{2014}" ? 0.35 : 1))
            Text(label).font(NotchType.mono(8.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).minimumScaleFactor(0.8)
            if let tag { CapsText(tag, tint: Color(hex: "#9DB6FF"), size: 8.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            CapsText(loaded ? "No laps \(range == .today ? "today" : "in \(range.rawValue)")" : "Reading sessions\u{2026}", tint: .white.opacity(0.5), size: 10)
            Text("Claude Code and Codex sessions become laps on their own, from their logs and git. Nothing to start.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reload() async {
        let since = range.start(now)
        let laps: [Lap]
        if !Self.preview.isEmpty {
            laps = Self.preview
        } else {
            hub.flushNow()
            try? await Task.sleep(for: .milliseconds(150))
            let hooked = await hub.lapRecorder?.laps(since: since) ?? []
            let hidden = LapPrivacy.hiddenFolders()
            let logged = await SessionLapReader.shared.laps(since: since, hidden: hidden)
            laps = LapBoard.merge(hook: hooked.filter { !LapPrivacy.isHidden($0.repoPath, hidden: hidden) }, log: logged)
        }
        let next = LapBoard.cards(laps)
        if next != cards { cards = next }
        loaded = true
        for card in next where now.timeIntervalSince(card.endedAt) >= ReworkReader.window {
            if let share = await ReworkReader.shared.rework(repo: card.repoPath, commits: card.commits, endedAt: card.endedAt) {
                rework[card.id] = share
            }
        }
    }

    private func share(_ card: LapCard, _ level: LapExport.Level) {
        let text = LapExport.render(card.lanes, level: level, format: .markdown)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = "Copied \(level.title.lowercased()) \u{00B7} masked" }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = nil }
        }
    }
}

/// One lap card: title and total time, a lane per agent, the numbers, and
/// (selected) trim, split, hide and share.
private struct LapCardView: View {
    let card: LapCard
    let isSelected: Bool
    let isHidden: Bool
    let rework: Double?
    let reworkPending: Bool
    let onSelect: () -> Void
    let onEdit: ((inout LapEdits) -> Void) -> Void
    let onShare: (LapExport.Level) -> Void

    enum Mode { case none, trim, split, share }
    @State private var mode: Mode
    @State private var trimStart: CGFloat = 0
    @State private var trimEnd: CGFloat = 1
    @State private var sharedLevel: LapExport.Level?

    init(card: LapCard, isSelected: Bool, isHidden: Bool, rework: Double?, reworkPending: Bool,
         onSelect: @escaping () -> Void, onEdit: @escaping ((inout LapEdits) -> Void) -> Void,
         onShare: @escaping (LapExport.Level) -> Void, startSharing: Bool = false) {
        self.card = card
        self.isSelected = isSelected
        self.isHidden = isHidden
        self.rework = rework
        self.reworkPending = reworkPending
        self.onSelect = onSelect
        self.onEdit = onEdit
        self.onShare = onShare
        _mode = State(initialValue: startSharing ? .share : .none)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: onSelect) {
                HStack(alignment: .firstTextBaseline) {
                    Text(card.title)
                        .font(NotchType.mono(12.5))
                        .foregroundStyle(.white.opacity(isHidden ? 0.45 : 0.95))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(duration(card.span))
                        .font(NotchType.mono(12))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(card.project) \u{00B7} \(card.startedAt.formatted(date: .abbreviated, time: .shortened))")

            lanes
            CapsText(statsLine, tint: .white.opacity(0.45), size: 9)
            CapsText(qualityLine, tint: .white.opacity(0.3), size: 8.5)
            if isSelected {
                if mode == .share { sharePanel } else { actions }
            }
        }
        .notchCard(highlight: isSelected ? Color(hex: "#9DB6FF") : nil)
        .opacity(isHidden ? 0.6 : 1)
        .contextMenu {
            Button(isHidden ? "Unhide" : "Hide") { toggleHidden() }
            Button("Trim\u{2026}") { if !isSelected { onSelect() }; mode = .trim }
            Button("Split\u{2026}") { if !isSelected { onSelect() }; mode = .split }
            Button("Undo trims and splits") { onEdit { $0.trims[base] = nil; $0.splits[base] = nil } }
            Divider()
            ForEach(LapExport.Level.allCases) { level in Button("Copy \(level.title.lowercased())") { onShare(level) } }
        }
    }

    /// Splits make ids "card#2"; trims and splits belong to the original card.
    private var base: String { String(card.id.split(separator: "#").first ?? Substring(card.id)) }

    private var statsLine: String {
        let agent = Int((card.agentSeconds / 60).rounded())
        let handsOn = card.handsOnSeconds.map { "\(Int(($0 / 60).rounded()))" } ?? "\u{2014}"
        return "\(agent) agent min \u{00B7} \(handsOn) hands-on \u{00B7} \(card.stepIns) step-in\(card.stepIns == 1 ? "" : "s") \u{00B7} \(card.commits.count) commit\(card.commits.count == 1 ? "" : "s")"
    }

    private var qualityLine: String {
        let focus = card.focus.map { "focus \(Int(($0 * 100).rounded()))%" } ?? "focus \u{2014}"
        let drift = card.driftSeconds.map { "drift \(Int(($0 / 60).rounded()))m" } ?? "drift \u{2014}"
        let reworkText: String
        if card.commits.isEmpty { reworkText = "rework \u{2014} no commits" }
        else if reworkPending { reworkText = "rework after 7 days" }
        else { reworkText = rework.map { "rework \(Int(($0 * 100).rounded()))%" } ?? "rework \u{2014}" }
        return "\(focus) \u{00B7} \(drift) \u{00B7} \(reworkText)"
    }

    private var lanes: some View {
        GeometryReader { proxy in
            let trackX: CGFloat = 28
            let width = max(1, proxy.size.width - trackX)
            ZStack(alignment: .topLeading) {
                VStack(spacing: 7) {
                    ForEach(card.lanes, id: \.id) { lane in
                        HStack(spacing: 8) {
                            AgentToolTile(tool: lane.kind.displayName, size: 20)
                                .help("\(lane.kind.displayName) \u{00B7} \(lane.task ?? lane.project)")
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.06)).frame(height: 7)
                                Capsule()
                                    .fill(lane.commits.isEmpty ? Color(hex: "#5B83E0") : Color(hex: "#6FCF97"))
                                    .frame(width: max(5, x(lane.endedAt, width) - x(lane.startedAt, width)), height: 7)
                                    .offset(x: x(lane.startedAt, width))
                                ForEach(Array(lane.steps.enumerated()), id: \.offset) { _, step in
                                    if step.isStepIn {
                                        Capsule().fill(DroppyUI.amber).frame(width: 2.5, height: 15).offset(x: x(step.date, width) - 1.25)
                                    }
                                }
                            }
                            .frame(height: 18)
                        }
                    }
                }
                if mode == .trim { trimOverlay(width: width).offset(x: trackX) }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                guard mode == .split else { return }
                let fraction = (value.location.x - trackX) / width
                guard fraction > 0.02, fraction < 0.98 else { return }
                let date = card.startedAt.addingTimeInterval(card.span * Double(fraction))
                onEdit { $0.splits[base, default: []].append(date) }
                mode = .none
            })
        }
        .frame(height: CGFloat(card.lanes.count) * 25 - 7)
    }

    private func trimOverlay(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, trimStart * width))
            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, (1 - trimEnd) * width)).offset(x: trimEnd * width)
            handle.offset(x: trimStart * width - 3)
                .gesture(DragGesture().onChanged { trimStart = min(max(0, $0.location.x / width), trimEnd - 0.05) })
            handle.offset(x: trimEnd * width - 3)
                .gesture(DragGesture().onChanged { trimEnd = max(min(1, $0.location.x / width), trimStart + 0.05) })
        }
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity)
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 6).frame(maxHeight: .infinity)
            .shadow(color: .black.opacity(0.5), radius: 2)
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 6) {
            switch mode {
            case .trim:
                CapsText("Drag the ends", tint: .white.opacity(0.4), size: 9)
                Spacer(minLength: 0)
                KeycapButton(title: "Cancel", key: "") { mode = .none; trimStart = 0; trimEnd = 1 }
                KeycapButton(title: "Trim", key: "", style: .primary) {
                    let start = card.startedAt.addingTimeInterval(card.span * Double(trimStart))
                    let end = card.startedAt.addingTimeInterval(card.span * Double(trimEnd))
                    onEdit { $0.trims[base] = LapEdits.Trim(start: start, end: end) }
                    mode = .none; trimStart = 0; trimEnd = 1
                }
            case .split:
                CapsText("Click a lane where it should split", tint: .white.opacity(0.4), size: 9)
                Spacer(minLength: 0)
                KeycapButton(title: "Cancel", key: "") { mode = .none }
            case .none:
                KeycapButton(title: "Trim", key: "") { mode = .trim }
                KeycapButton(title: "Split", key: "") { mode = .split }
                KeycapButton(title: isHidden ? "Unhide" : "Hide", key: "") { toggleHidden() }
                Spacer(minLength: 0)
                KeycapButton(title: "Share", key: "") { withAnimation(.snappy(duration: 0.2)) { mode = .share } }
                    .help("See what gets masked, then copy Stats only, + Summary or + Replay")
            case .share:
                EmptyView()
            }
        }
    }

    /// Aria's share step: the lines sharing would change, masked parts marked,
    /// beside the three levels. Only the masked text is ever drawn here.
    private var sharePanel: some View {
        let lines = ShareMask.previewLines(card.lanes)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                if lines.isEmpty {
                    Text("Nothing secret in this lap. Paths, hosts and user names are masked anyway.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(Self.attributed(line))
                            .font(NotchType.mono(10.5))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
                Button { withAnimation(.snappy(duration: 0.2)) { mode = .none; sharedLevel = nil } } label: {
                    CapsText("Done", tint: .white.opacity(0.45), size: 9)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                ForEach(LapExport.Level.allCases) { level in
                    KeycapButton(title: level == .stats ? "Stats only" : "+ \(level.title)", key: "",
                                 style: (sharedLevel ?? .stats) == level ? .primary : .secondary) {
                        sharedLevel = level
                        onShare(level)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Share this lap, masked")
    }

    static func attributed(_ line: [ShareMask.Segment]) -> AttributedString {
        var result = AttributedString()
        for segment in line {
            var piece = AttributedString(segment.text)
            if segment.masked {
                piece.foregroundColor = Color(hex: "#FF7A70")
                piece.backgroundColor = Color(hex: "#FF7A70").opacity(0.14)
            } else {
                piece.foregroundColor = .white.opacity(0.55)
            }
            result += piece
        }
        return result
    }

    private func toggleHidden() {
        let id = card.id
        onEdit { edits in if edits.hidden.contains(id) { edits.hidden.remove(id) } else { edits.hidden.insert(id) } }
    }

    private func x(_ date: Date, _ width: CGFloat) -> CGFloat {
        guard card.span > 0 else { return 0 }
        return CGFloat(min(1, max(0, date.timeIntervalSince(card.startedAt) / card.span))) * width
    }

    private func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

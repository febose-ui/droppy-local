import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Whether Home is showing Playing Next, and how many tracks it lists. Kept
/// apart from the player so the panel resizes without observing every poll.
@MainActor
final class HomeQueueState: ObservableObject {
    static let shared = HomeQueueState()
    @Published var isOpen = false
    @Published var rows = 0

    static let rowHeight: CGFloat = 42
    static let maxRows = 4

}

/// The first page, laid out like Droppy's Now Playing: artwork and waveform,
/// the scrubber, then queue, transport and output on one row. Under it sits the
/// day (lesson, homework, agents), with Playing Next under it while the queue is open.
struct ShelfHomePage: View {
    let accent: Color
    let store: DroppyStore?
    var onOpenMusic: () -> Void = {}
    var onOpen: (NotchHUDView.Tab) -> Void = { _ in }
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var queue = HomeQueueState.shared
    /// Read off the main actor in `.task`: a `@State` default is evaluated on
    /// every re-init of this view, and each Core Audio property read is IPC.
    @State private var output: AudioOutput.Device?
    @State private var outputs: [AudioOutput.Device] = []

    var body: some View {
        VStack(spacing: 0) {
            playerRow
            progressRow.padding(.top, 10)
            controlRow.padding(.top, 6)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.top, 12).padding(.bottom, 10)
            if let store {
                HomeDayStrip(store: store, onOpen: onOpen, showsSecondRow: !queue.isOpen)
                    .padding(.top, 2)
                // The page keeps the shared height, so use the room below the
                // strip for the rest of the day rather than leaving a void.
                // Playing Next takes this space when the queue is open.
                if !queue.isOpen {
                    HomeAgenda()
                        .padding(.top, DroppyUI.Space.l)
                        .transition(.opacity)
                }
            }
            // The page is as tall as every other, so Playing Next sits under
            // the day instead of replacing it.
            if queue.isOpen {
                PlayingNextList(player: player)
                    .padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, ShelfMetrics.homeTop)
        .padding(.horizontal, ShelfMetrics.schoolInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: player.trackName) { _, _ in
            if queue.isOpen { player.refreshQueue() }
        }
        .onChange(of: player.upNext.count, initial: true) { _, count in
            if queue.rows != count {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { queue.rows = count }
            }
        }
    }

    private var playerRow: some View {
        HStack(spacing: 12) {
            Button(action: onOpenMusic) {
                ArtworkTile(cornerRadius: 10)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(L10n.s("Open volume and output"))
            .help(L10n.s("Volume and output"))

            VStack(alignment: .leading, spacing: 1) {
                Text(player.trackName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.artistName)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HomeWaveform(isPlaying: player.isPlaying, tint: player.artworkTint ?? accent)
                .frame(width: 26, height: 16)
                .padding(.bottom, 16)
        }
    }

    private var progressRow: some View {
        HStack(spacing: 8) {
            Text(islandClock(player.elapsed))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(.white.opacity(0.85))
                        .frame(width: max(5, proxy.size.width * player.progress))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                })
            }
            .frame(height: 5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s("Playback position"))
            .accessibilityValue(L10n.f("%lld percent", Int(player.progress * 100)))
            .accessibilityAdjustableAction { direction in
                player.seek(toFraction: IslandAccessibility.seekFraction(
                    current: player.progress, forward: direction == .increment))
            }
            // Keyboard path to the same seek the drag and VoiceOver give.
            .focusable()
            .onKeyPress(.leftArrow) {
                player.seek(toFraction: IslandAccessibility.seekFraction(current: player.progress, forward: false))
                return .handled
            }
            .onKeyPress(.rightArrow) {
                player.seek(toFraction: IslandAccessibility.seekFraction(current: player.progress, forward: true))
                return .handled
            }
            Text("-" + islandClock(max(0, player.duration - player.elapsed)))
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.55))
    }

    /// Queue on the left, output on the right, transport dead centre between.
    private var controlRow: some View {
        ZStack {
            HStack(spacing: 18) {
                control("backward.fill", size: 17, label: L10n.s("Previous track")) { player.previous() }
                control(player.isPlaying ? "pause.fill" : "play.fill", size: 23, label: player.isPlaying ? L10n.s("Pause") : L10n.s("Play")) { player.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                control("forward.fill", size: 17, label: L10n.s("Next track")) { player.next() }
            }
            HStack {
                queueButton
                Spacer()
                outputMenu
            }
        }
        .frame(height: 32)
    }

    private var queueButton: some View {
        Button {
            let opening = !queue.isOpen
            if opening { player.refreshQueue() }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { queue.isOpen = opening }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(queue.isOpen ? 1 : 0.6))
                .frame(width: 34, height: 32)
                .background {
                    if queue.isOpen {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(queue.isOpen ? L10n.s("Hide Playing Next") : L10n.s("Show Playing Next"))
        .help(L10n.s("Playing Next"))
    }

    private var outputMenu: some View {
        Menu {
            ForEach(outputs) { device in
                Button {
                    Task {
                        if await AudioOutput.setDefaultOffMain(device.id) { output = device }
                    }
                } label: {
                    Label(device.name, systemImage: device.id == output?.id ? "checkmark" : device.symbol)
                }
            }
            Divider()
            Button(L10n.s("Volume…"), action: onOpenMusic)
        } label: {
            Image(systemName: output?.symbol ?? "laptopcomputer")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(output.map { L10n.f("Sound output: %@", $0.name) } ?? L10n.s("Sound output"))
        .help(output.map { L10n.f("Playing on %@", $0.name) } ?? L10n.s("Sound output"))
        .task {
            let (list, current) = await AudioOutput.snapshotOffMain()
            outputs = list
            output = current
        }
    }

    private func control(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(.white)
                .frame(width: 38, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }
}

/// The small equaliser beside the title. It moves while music plays and rests
/// as short bars when paused, tinted from the artwork.
struct HomeWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPlaying: Bool
    let tint: Color
    private let weights: [CGFloat] = [0.5, 0.85, 0.6, 1.0, 0.7, 0.4]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !isPlaying || reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(weights.indices, id: \.self) { index in
                    let phase = isPlaying ? sin(time * 7 + Double(index) * 1.7) * 0.5 + 0.5 : 0.12
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.5, height: 3 + 12 * weights[index] * CGFloat(phase))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(isPlaying ? 1 : 0.55)
        .accessibilityHidden(true)
    }
}

/// What plays after this track. Clicking one plays it now.
struct PlayingNextList: View {
    @ObservedObject var player: NowPlayingService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if player.upNext.isEmpty {
                Text(player.upNextNote ?? L10n.s("Looking for what's next…"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
            } else {
                Text(L10n.s("Playing Next"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(height: 16)
                    .padding(.bottom, 6)
                // Takes the room Home has left and scrolls past it, so the
                // page never grows (every page is one height).
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(player.upNext.prefix(HomeQueueState.maxRows)) { track in
                            row(track)
                        }
                    }
                }
            }
        }
    }

    private func row(_ track: QueuedTrack) -> some View {
        Button { player.play(track) } label: {
            HStack(spacing: 10) {
                Group {
                    if let image = player.upNextArtwork[track.id] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text(track.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: HomeQueueState.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HoverRowStyle(base: 0))
        .padding(.horizontal, -6)
        .help(L10n.f("Play %@", track.name))
    }
}

/// Lesson, homework and agents on Home. Each one opens its full page.
struct HomeDayStrip: View {
    @ObservedObject var store: DroppyStore
    let onOpen: (NotchHUDView.Tab) -> Void
    /// Playing Next needs the page's remaining height, so the extra row steps
    /// aside while the queue is open (otherwise the last tracks get clipped).
    var showsSecondRow = true
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.l) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HStack(alignment: .top, spacing: 14) {
                    lesson(at: context.date)
                    homework
                    HomeAgentsBlock { onOpen(.agents) }
                }
            }
            // A second row fills the rest of the shared page height with the
            // parts of Droppy the top row doesn't cover.
            if showsSecondRow {
                HStack(alignment: .top, spacing: 14) {
                    HomeNotesBlock(store: store) { onOpen(.notes) }
                    HomeClipsBlock { onOpen(.clipboard) }
                    HomeMacBlock()
                }
            }
        }
    }

    private func lesson(at now: Date) -> some View {
        // The Schedule page's Now / Next: no tutor time, deadlines or all-day entries.
        let slots = calendar.nowAndNext(on: now, now: now)
        let next = slots.current ?? slots.next
        return HomeBlock(
            label: next.map { $0.start <= now ? L10n.s("Now") : L10n.s("Next") } ?? L10n.s("Today"),
            tint: next == nil ? nil : Color(hex: 0x3B82F6),
            value: next?.title ?? L10n.s("No more lessons"),
            detail: next.map { L10n.f("%@ – %@", islandShortTime($0.start), islandShortTime($0.end)) } ?? L10n.s("See your day")
        ) { onOpen(.today) }
    }

    private var homework: some View {
        let pending = store.pendingHomework(store.allHomework(calendar.homework))
        return HomeBlock(
            label: L10n.s("Homework"),
            tint: pending.isEmpty ? nil : DroppyUI.amber,
            value: pending.isEmpty ? L10n.s("All done") : L10n.f("%lld to do", pending.count),
            detail: pending.first?.homeworkDisplayTitle ?? L10n.s("Nothing due")
        ) { onOpen(.homework) }
    }
}

/// Apart from the strip so agent polls only redraw this.
struct HomeAgentsBlock: View {
    let action: () -> Void
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let working = monitor.sessions.filter(\.isWorking)
        if let waiting = hub.pending.first {
            HomeBlock(label: L10n.s("Agents"), tint: DroppyUI.amber, value: L10n.f("Approve %@", waiting.request.tool),
                      detail: L10n.f("%@ is waiting", waiting.request.agentType.shortName), action: action)
        } else {
            HomeBlock(label: L10n.s("Agents"), tint: working.isEmpty ? nil : AgentDisplayState.running.tint,
                      value: working.isEmpty ? L10n.s("None running") : L10n.f("%lld running", working.count),
                      detail: working.first?.task ?? L10n.s("Claude Code, Codex, T3"), action: action)
        }
    }
}

/// Notes left and the one due soonest, isolated so a store write redraws one block.
struct HomeNotesBlock: View {
    @ObservedObject var store: DroppyStore
    let action: () -> Void

    var body: some View {
        let pending = NoteDue.ordered(store.notes).pending
        let overdue = pending.contains { NoteDue.isOverdue($0) }
        HomeBlock(label: L10n.s("Notes"), tint: overdue ? DroppyUI.test : (pending.isEmpty ? DroppyUI.mint : DroppyUI.amber),
                  value: pending.isEmpty ? L10n.s("All done") : L10n.f("%lld to do", pending.count),
                  detail: pending.first?.text.components(separatedBy: .newlines).first ?? L10n.s("Add one in Notes"),
                  action: action)
    }
}

/// How many clips are kept, isolated from the player's row.
struct HomeClipsBlock: View {
    @ObservedObject private var clipboard = HomeClipsSource.service
    let action: () -> Void

    var body: some View {
        let latest = clipboard.items.first
        HomeBlock(label: L10n.s("Clips"), tint: DroppyUI.accent,
                  value: clipboard.items.isEmpty ? L10n.s("None yet")
                      : L10n.f("%lld %@", clipboard.items.count, clipboard.items.count == 1 ? L10n.s("clip") : L10n.s("clips")),
                  detail: latest.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? "" }
                      ?? L10n.s("Copy something"),
                  action: action)
    }
}

/// Battery, CPU and memory. No page behind it, so it isn't drawn as a button.
struct HomeMacBlock: View {
    @ObservedObject private var stats = SystemStatsService.shared

    var body: some View {
        let cpu = L10n.f("CPU %lld%%", Int((stats.cpuUsageFraction * 100).rounded()))
        let memory = String(format: "%.1f GB", Double(stats.memory.usedBytes) / 1_073_741_824)
        HomeBlock(label: L10n.s("Mac"), tint: stats.battery.hasBattery && stats.battery.level <= 20 ? DroppyUI.test : nil,
                  value: stats.battery.hasBattery ? (stats.battery.isCharging ? L10n.f("%lld%% · charging", stats.battery.level) : L10n.f("%lld%%", stats.battery.level)) : cpu,
                  detail: stats.battery.hasBattery ? L10n.f("%@ · %@", cpu, memory) : memory)
    }
}

struct HomeBlock: View {
    let label: String
    let tint: Color?
    let value: String
    let detail: String
    var action: (() -> Void)? = nil

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(DroppyPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L10n.f("%@, %@, %@", label, value, detail))
                .accessibilityHint(L10n.f("Opens %@", label))
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            CapsText(label, tint: tint ?? .white.opacity(0.5), size: 9.5)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

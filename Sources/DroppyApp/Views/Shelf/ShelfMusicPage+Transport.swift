import AppKit
import SwiftUI

extension ShelfMusicPage {
    /// Scrubber, transport and volume: the part of the page that doesn't change.
    var transport: some View {
        VStack(spacing: 0) {
            progressRow
            controlRow.padding(.top, DroppyUI.Space.s)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.top, DroppyUI.Space.ml).padding(.bottom, DroppyUI.Space.m)
            IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
        }
    }

    var progressRow: some View {
        let shown = scrub ?? player.progress
        let elapsed = scrub.map { $0 * player.duration } ?? player.elapsed
        let active = hoversScrubber || scrub != nil
        return HStack(spacing: 8) {
            Text(islandClock(elapsed))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(active ? 0.22 : 0.16))
                    Capsule().fill(.white.opacity(active ? 1 : 0.85))
                        .frame(width: max(5, proxy.size.width * shown))
                }
                .frame(height: active ? 8 : 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { scrub = MusicScrub.fraction(x: $0.location.x, width: proxy.size.width) }
                        .onEnded { value in
                            player.seek(toFraction: MusicScrub.fraction(x: value.location.x, width: proxy.size.width))
                            scrub = nil
                        }
                )
                .onHover { hoversScrubber = $0 }
            }
            .frame(height: 18)
            // Between polls the bar glides rather than stepping once a second.
            .animation(reduceMotion || scrub != nil ? nil : .linear(duration: 0.9), value: player.progress)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: active)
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
            Text("-" + islandClock(max(0, player.duration - elapsed)))
        }
        .font(DroppyUI.bodyFont())
        .monospacedDigit()
        .foregroundStyle(DroppyUI.whiteForeground(0.55))
    }

    /// Queue on the left, output on the right, transport dead centre between.
    var controlRow: some View {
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

    var queueButton: some View {
        Button {
            let opening = !queue.isOpen
            if opening { player.refreshQueue() }
            withAnimation(DroppyUI.Motion.adaptive(.spring(response: 0.34, dampingFraction: 0.86), reduceMotion: reduceMotion)) { queue.isOpen = opening }
        } label: {
            Image(systemName: "list.bullet")
                .font(DroppyUI.titleFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(queue.isOpen ? 1 : 0.6))
                .frame(width: 34, height: 32)
                .background {
                    if queue.isOpen {
                        RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous).fill(.white.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(queue.isOpen ? L10n.s("Hide Playing Next") : L10n.s("Show Playing Next"))
        .help(L10n.s("Playing Next"))
    }

    var outputMenu: some View {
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
            Button(L10n.s("Choose audio output")) {
                withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { outputPicker.isOpen = true }
            }
        } label: {
            Image(systemName: output?.symbol ?? "laptopcomputer")
                .font(DroppyUI.titleFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(0.6))
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(output.map { L10n.f("Sound output: %@", $0.name) } ?? L10n.s("Sound output"))
        .help(output.map { L10n.f("Playing on %@", $0.name) } ?? L10n.s("Sound output"))
        .task {
            let (list, current) = await AudioOutput.cachedSnapshotOffMain()
            outputs = list
            output = current
        }
    }

    func control(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.font(size))
                .foregroundStyle(.white)
                .frame(width: 38, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }
}

/// The scrubber's arithmetic, kept apart so it can be tested: a pointer
/// position along the bar is a fraction of the track, never outside 0...1 even
/// when the drag leaves the bar.
enum MusicScrub {
    static func fraction(x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return Double(min(1, max(0, x / width)))
    }
}

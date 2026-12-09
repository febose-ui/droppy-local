import SwiftUI

/// AgentSessionSheet — the detail sections: checkpoints with undo, hand-offs,
/// the steer field and the action bar. Split from the sheet; same struct.
extension AgentSessionSheet {
    // MARK: Checkpoints

    func checkpointSection(_ session: HookSession) -> some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Checkpoints"))
            ForEach(session.checkpoints.reversed()) { checkpoint in
                VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                    HStack(spacing: DroppyUI.Space.s) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 16)
                        Text(checkpoint.label)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.text.opacity(checkpoint.undone ? 0.45 : 0.9))
                            .lineLimit(1)
                        Spacer(minLength: DroppyUI.Space.s)
                        Text(checkpoint.date, format: .dateTime.hour().minute())
                            .font(DroppyUI.number(9.5, .medium))
                            .foregroundStyle(DroppyUI.textTertiary)
                        if checkpoint.undone {
                            Text(L10n.s("Undone"))
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(DroppyUI.textTertiary)
                        } else if confirming != checkpoint.id {
                            Button(L10n.s("Undo to here")) { withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { confirming = checkpoint.id } }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.semibold))
                                .foregroundStyle(DroppyUI.amber)
                        }
                    }
                    if confirming == checkpoint.id {
                        HStack(spacing: DroppyUI.Space.s) {
                            Text(L10n.s("Put the project's files back as they were? What's there now is saved as another checkpoint first."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: DroppyUI.Space.xs)
                            Button(L10n.s("Cancel")) { confirming = nil }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                            Button(L10n.s("Undo")) {
                                confirming = nil
                                onUndo(checkpoint)
                            }
                            .buttonStyle(.plain)
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(AgentInk.onBright)
                            .padding(.horizontal, DroppyUI.Space.m)
                            .frame(height: 22)
                            .background(DroppyUI.amber, in: Capsule())
                        }
                        .padding(DroppyUI.Space.s + 2)
                        .background(DroppyUI.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                    }
                }
                .id(checkpoint.id)
            }
        }
    }

    // MARK: Hand-offs

    var linkSection: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Hand-offs"))
            ForEach(links) { link in
                Button { onOpenLink(link) } label: {
                    HStack(spacing: DroppyUI.Space.s) {
                        Image(systemName: link.direction == .to ? "arrow.turn.up.right" : "arrow.turn.down.left")
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .frame(width: 16)
                        Text(link.direction == .to ? L10n.f("Handed to %@", link.tool) : L10n.f("Handed from %@", link.tool))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.text.opacity(0.9))
                            .fixedSize()
                        Text(link.task)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Steer

    var steerBar: some View {
        let name = AgentNames.short(row.viaName ?? row.toolName)
        let trimmed = steerText.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DroppyUI.Space.s) {
                TextField(L10n.f("Tell %@ what to do next\u{2026}", name), text: $steerText)
                    .textFieldStyle(.plain)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.text)
                    .focused($steerFocused)
                    .onSubmit(submitSteer)
                Button(action: submitSteer) {
                    Image(systemName: "arrow.up")
                        .font(DroppyUI.bodyFont(.bold))
                        .foregroundStyle(trimmed.isEmpty ? DroppyUI.textTertiary : AgentInk.onBright)
                        .frame(width: 20, height: 20)
                        .background(trimmed.isEmpty ? DroppyUI.card : Color.white.opacity(0.92), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty)
                .accessibilityLabel(L10n.f("Send instruction to %@", name))
                .help(L10n.f("Send instruction to %@ on its next hook event", name))
            }
            .padding(.leading, DroppyUI.Space.m)
            .padding(.trailing, 5)
            .frame(height: 30)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(steerFocused ? DroppyUI.strokeStrong : DroppyUI.stroke, lineWidth: 1)
            }
            if let receipt = steerReceipt, now.timeIntervalSince(receipt.date) < 20 {
                let statusText: String = switch receipt.status {
                case .queued: L10n.s("Queued for next step")
                case .delivered: L10n.s("Instruction delivered")
                case .sentWithDenial: L10n.s("Sent instead of approval")
                }
                Text(L10n.f("%@ \u{00B7} %@", statusText, receipt.text))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(receipt.status == .delivered ? AgentDisplayState.done.tint : DroppyUI.amber)
                    .lineLimit(1)
            }
        }
    }

    func submitSteer() {
        let trimmed = steerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSteer?(trimmed)
        steerText = ""
    }

    // MARK: Actions

    var actionBar: some View {
        HStack(spacing: DroppyUI.Space.s) {
            SheetButton(title: L10n.s("Open terminal"), symbol: "terminal", enabled: canOpenTerminal, action: onOpenTerminal)
                .help(canOpenTerminal ? L10n.s("Bring its terminal tab to the front") : L10n.s("It isn't running in a terminal"))
            SheetButton(title: L10n.s("Jump to"), symbol: "arrow.up.forward.app", enabled: canJump, action: onJump)
                .help(L10n.s("Switch to the app it runs in"))
            Spacer(minLength: 0)
            if canStop {
                SheetButton(title: stopArmed ? L10n.s("Stop it?") : L10n.s("Stop"), symbol: "stop.fill", style: stopArmed ? .destructiveFilled : .destructive) {
                    if stopArmed {
                        stopArmed = false
                        onStop()
                    } else {
                        withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { stopArmed = true }
                    }
                }
                .help(L10n.s("Deny what it's waiting on, or interrupt it as Ctrl-C would"))
                .task(id: stopArmed) {
                    guard stopArmed else { return }
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { stopArmed = false }
                }
            }
        }
    }
}

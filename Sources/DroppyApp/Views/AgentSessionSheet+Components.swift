import SwiftUI

struct StepLine: View {
    let step: ReplayStep

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            // A rail behind the icons ties the steps into one timeline. The
            // opaque node punches a gap in it so each step reads as a point.
            ZStack {
                Rectangle()
                    .fill(tint.opacity(0.32))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                Circle()
                    .fill(DroppyUI.panel)
                    .frame(width: 15, height: 15)
                Circle()
                    .fill(tint.opacity(0.16))
                    .frame(width: 12, height: 12)
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            .frame(width: 16)
            Text(step.text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.text.opacity(step.isStepIn ? 0.95 : 0.72))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: DroppyUI.Space.s)
            Text(step.date, format: .dateTime.hour().minute())
                .font(DroppyUI.number(9.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize()
        }
        .frame(height: 22)
        .help(step.text)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch step.kind {
        case .prompt: "text.bubble"
        case .read: "doc.text"
        case .edit: "pencil"
        case .ran: "terminal"
        case .failed: "xmark.octagon"
        case .askedToRun: "questionmark.circle"
        case .allowed, .alwaysAllowed, .autoAllowed: "checkmark.circle"
        case .denied: "hand.raised"
        case .steered: "arrow.turn.down.right"
        case .committed: "arrow.triangle.branch"
        case .other: "circle.dashed"
        }
    }

    private var tint: Color {
        switch step.kind {
        case .failed, .denied: DroppyUI.test
        case .askedToRun: DroppyUI.amber
        case .allowed, .alwaysAllowed, .autoAllowed, .committed: AgentDisplayState.done.tint
        case .prompt, .steered: DroppyUI.rest
        default: DroppyUI.textSecondary
        }
    }
}

/// A button in the sheet's action bar.
struct SheetButton: View {
    enum Style { case plain, destructive, destructiveFilled }
    let title: String
    let symbol: String
    var enabled = true
    var style: Style = .plain
    /// Why it is unavailable, when it is: VoiceOver gets the same words as the tooltip.
    var hint: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if let hint {
                button.accessibilityHint(hint)
            } else {
                button
            }
        }
    }

    private var button: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(DroppyUI.bodyFont(.semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .foregroundStyle(foreground)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 28)
                .background(background.opacity(hovering && enabled ? 0.8 : 1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch style {
        case .plain: DroppyUI.text.opacity(0.9)
        case .destructive: DroppyUI.test
        case .destructiveFilled: AgentInk.onBright
        }
    }

    private var background: Color {
        switch style {
        case .plain: DroppyUI.cardRaised
        case .destructive: DroppyUI.test.opacity(0.14)
        case .destructiveFilled: DroppyUI.test
        }
    }
}

/// A hand-off between two sessions, as the sheet shows it.
struct AgentSessionLink: Identifiable, Equatable {
    enum Direction { case to, from }
    let id: String
    let direction: Direction
    let tool: String
    let task: String
    /// The other session's row, when it's on the list.
    let rowID: String?
}

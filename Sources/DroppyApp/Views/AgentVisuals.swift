import SwiftUI

enum AgentInk {
    /// Text on the emerald and amber fills.
    static let onBright = Color.black.opacity(0.85)
}

enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

extension View {
    /// The look every sheet over the Agents list shares.
    func agentSheetChrome() -> some View {
        padding(DroppyUI.Space.l)
            .background(DroppyUI.panel, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.strokeStrong, lineWidth: 1)
            }
    }
}

// MARK: Empty state

struct AgentsEmptyState: View {
    let start: () -> Void

    var body: some View {
        VStack(spacing: DroppyUI.Space.l) {
            VStack(spacing: DroppyUI.Space.m) {
                AgentOrb(state: .observing, size: 9, breathes: false)
                Text(L10n.s("No agents running"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(DroppyUI.text.opacity(0.9))
                Button(action: start) {
                    Label(L10n.s("Start an agent"), systemImage: "plus")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, DroppyUI.Space.l)
                        .frame(height: 28)
                        .background(.white.opacity(0.92), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Start Claude Code, Codex or OpenCode in a project"))
            }
            // The page keeps its full height even with nothing running, so
            // use the room for a short guide instead of leaving a black void.
            VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                CapsText(L10n.s("HOW IT WORKS"), tint: DroppyUI.textTertiary, size: 9.5)
                AgentHowToRow(symbol: "terminal", tint: AgentDisplayState.running.tint,
                              title: L10n.s("Start one"), detail: L10n.s("Claude Code, Codex or OpenCode in a folder"))
                AgentHowToRow(symbol: "hand.raised", tint: DroppyUI.amber,
                              title: L10n.s("Approve here"), detail: L10n.s("Commands ask in the notch when one needs you"))
                AgentHowToRow(symbol: "clock.arrow.circlepath", tint: AgentDisplayState.done.tint,
                              title: L10n.s("Follow along"), detail: L10n.s("Live steps and checkpoints live in each session"))
            }
            .padding(DroppyUI.Space.l)
            .frame(maxWidth: 320, alignment: .leading)
            .notchSurface()
        }
    }
}

/// One static line in the empty state's short guide.
struct AgentHowToRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            Image(systemName: symbol)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Orb

/// A dot in the state's colour. Live states breathe, unless Reduce Motion is on.
struct AgentOrb: View {
    let state: AgentDisplayState
    var size: CGFloat = 8
    var breathes = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = false

    var body: some View {
        let live = breathes && state.isLive && !reduceMotion
        ZStack {
            Circle()
                .fill(state.tint.opacity(0.28))
                .frame(width: size * 2, height: size * 2)
                .scaleEffect(live ? (inhale ? 1 : 0.55) : 0.55)
                .opacity(live ? (inhale ? 0.0 : 0.9) : 0)
            Circle()
                .fill(state.tint)
                .frame(width: size, height: size)
                .scaleEffect(live && inhale ? 1.08 : 1)
        }
        .frame(width: size * 2, height: size * 2)
        .animation(DroppyUI.Motion.adaptive(.easeInOut(duration: 0.25), reduceMotion: reduceMotion), value: state)
        .onAppear { if live { start() } }
        .onChange(of: live) { _, now in if now { start() } else { inhale = false } }
        .accessibilityLabel(state.label)
    }

    private func start() {
        inhale = false
        withAnimation(.easeInOut(duration: state == .waiting ? 0.8 : 1.6).repeatForever(autoreverses: false)) { inhale = true }
    }
}

// MARK: Rows

/// A small action in a row's right-click menu.

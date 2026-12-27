import SwiftUI

enum AgentInk {
    /// Text on the emerald and amber fills.
    static let onBright = Color.black.opacity(0.85)
}

enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

/// The tooltip every row shares: the tool, the project and task (or whichever
/// one exists), and what a click does. Long names that truncate on the row stay
/// readable here.
func agentRowHelp(_ row: AgentRowModel) -> String {
    let name: String
    if row.hasRealProject, row.hasRealTitle, row.project != row.title {
        name = L10n.f("%@ \u{00B7} %@", row.project, row.title)
    } else if row.hasRealProject {
        name = row.project
    } else if row.hasRealTitle {
        name = row.title
    } else {
        name = L10n.s("no project")
    }
    return L10n.f("%@ \u{00B7} %@ \u{00B7} click for the session", row.toolName, name)
}

extension View {
    /// The frosted Liquid Glass look every sheet over the Agents list shares.
    /// Deep smoked obsidian keeps underlying session rows from ghosting through.
    func agentSheetChrome() -> some View {
        padding(DroppyUI.Space.l)
            .background {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .fill(DroppyUI.panel.opacity(0.92))
            }
            .notchSurface(corner: DroppyUI.rTile)
            .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }
}


/// Vertical room reserved for the custom Agents empty state. Fonts scale with
/// Dynamic Type while the fixed spacing does not, so the height grows by less
/// than the type scale itself; the important invariant is that the content no
/// longer overflows its centred frame and slides underneath the pinned header.
enum AgentsEmptyStateLayout {
    static func frameHeight(scale: CGFloat) -> CGFloat {
        280 + max(0, scale - 1) * 120
    }
}

// MARK: Empty state

struct AgentsEmptyState: View {
    let start: () -> Void

    var body: some View {
        VStack(spacing: DroppyUI.Space.l) {
            VStack(spacing: DroppyUI.Space.m) {
                AgentOrb(state: .observing, size: 9, breathes: false)
                    .accessibilityHidden(true)
                Text(L10n.s("No agents running"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(DroppyUI.text.opacity(0.9))
                Button(action: start) {
                    Label(L10n.s("Start an agent"), systemImage: "plus")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, DroppyUI.Space.l)
                        .frame(height: 28)
                        .background(
                            LinearGradient(
                                colors: [.white, Color.white.opacity(0.9)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            in: Capsule()
                        )
                        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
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
                .font(.system(size: 11, weight: .semibold))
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
        .accessibilityElement(children: .combine)
    }
}

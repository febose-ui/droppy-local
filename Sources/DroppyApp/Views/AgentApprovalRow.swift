import SwiftUI

/// A row whose agent is waiting on you: the row itself, softly lit amber, the
/// command it wants to run, and Deny / Approve. Return approves, Esc denies,
/// Shift-Return always allows (also in the right-click menu), once the row
/// has been clicked, so an arriving request never takes the terminal's typing.
struct AgentApprovalRow: View {
    let row: AgentRowModel
    let item: PendingApproval
    let now: Date
    var island: IslandState?
    var autoFocus = true
    /// A sheet is open over the list: this row must not answer keys.
    var covered = false
    let open: () -> Void
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            Button(action: open) {
                AgentRowSummary(row: row, now: now).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(agentRowHelp(row))
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .modifier(ApprovalSurface())
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            if let rule = item.proposedRule {
                Button(L10n.f("Always allow \u{201C}%@\u{201D}", rule.label)) { hub.decide(item.id, .alwaysAllow) }
            }
        }
    }
}

/// The softly lit glass pane an approval sits on, shared by the row and an orphaned
/// card so both read as the same request.
private struct ApprovalSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rTile)
    }
}

/// "$ psql production -f migrate.sql" in an inset block.
private struct ApprovalCommand: View {
    let request: ApprovalRequest

    var body: some View {
        let shell = AlwaysAllowRule.isShell(request.tool)
        Text((shell ? "$ " : "\(request.tool) \u{00B7} ") + request.command)
            .font(NotchType.mono(11.5))
            .foregroundStyle(DroppyUI.text.opacity(0.92))
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, DroppyUI.Space.s + 1)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous).strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
            .accessibilityLabel(L10n.f("Wants to run %@", request.command))
            .help(request.command)
    }
}

/// Deny, Always (when a safe rule exists), and Approve.
private struct ApprovalChoices: View {
    let item: PendingApproval
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        // Once the hub has answered, the item leaves `pending`; keep the buttons
        // from taking a second click while the row fades out.
        let live = hub.pending.contains { $0.id == item.id }
        HStack(spacing: DroppyUI.Space.s) {
            ChoiceButton(title: L10n.s("Deny"), key: "esc", style: .deny, enabled: live) { hub.decide(item.id, .deny) }
            if let rule = item.proposedRule {
                ChoiceButton(title: L10n.s("Always"), key: "\u{21E7}\u{21B5}", style: .always, enabled: live) { hub.decide(item.id, .alwaysAllow) }
                    .help(L10n.f("Always allow \u{201C}%@\u{201D} in this repo", rule.label))
            }
            ChoiceButton(title: L10n.s("Approve"), key: "\u{21B5}", style: .allow, enabled: live) { hub.decide(item.id, .allow) }
        }
    }
}

/// What an approval's keys do. Return approves, Shift-Return always allows
/// (only when there is a rule to allow), Esc denies. A key does nothing unless
/// the row has focus and no sheet covers the list, so Esc meant to close a
/// sheet never denies a command waiting behind it.
enum ApprovalKeyPolicy {
    enum Decision: Equatable { case allow, alwaysAllow, deny }

    static func decision(for key: KeyEquivalent, shift: Bool, hasRule: Bool, focused: Bool, covered: Bool) -> Decision? {
        guard focused, !covered else { return nil }
        switch key {
        case .return:
            if shift { return hasRule ? .alwaysAllow : nil }
            return .allow
        case .escape:
            return .deny
        default:
            return nil
        }
    }
}

/// Keys for an approval (Return, Shift-Return, Esc) once it has focus, and
/// the amber edge that shows it has.
private struct ApprovalKeys: ViewModifier {
    let item: PendingApproval
    var island: IslandState?
    var autoFocus: Bool
    var covered = false
    @ObservedObject private var hub = AgentHub.shared
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.amber.opacity(focused ? 0.7 : 0.3), lineWidth: 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(phases: .down) { press in
                guard let decision = ApprovalKeyPolicy.decision(
                    for: press.key, shift: press.modifiers.contains(.shift), hasRule: item.proposedRule != nil,
                    focused: focused, covered: covered
                ) else { return .ignored }
                switch decision {
                case .allow: hub.decide(item.id, .allow)
                case .alwaysAllow: hub.decide(item.id, .alwaysAllow)
                case .deny: hub.decide(item.id, .deny)
                }
                return .handled
            }
            // A sheet opening over the list gives up the focus, so its keys
            // go to the sheet, not to a command the person can't see.
            .onChange(of: covered) { _, isCovered in
                if isCovered { focused = false }
            }
            .simultaneousGesture(TapGesture().onEnded {
                island?.makeKey()
                focused = true
            })
            .onChange(of: focused) { _, value in
                island?.isEditingText = value
                island?.lastInteraction = Date()
            }
            .onAppear {
                // Only when the island already has the keyboard (opened by shortcut or click).
                if autoFocus, NSApp.keyWindow is NotchPanel { focused = true }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.f("%@ wants to run %@", item.request.agentType.shortName, item.request.command))
    }
}

struct ConfirmationLine: View {
    let confirmation: HubConfirmation

    var body: some View {
        let tint = AgentDisplayState.done.tint
        HStack(spacing: DroppyUI.Space.s) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text(confirmation.text)
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 26)
        .notchSurface(tint: tint, corner: DroppyUI.rSmall)
        .help(confirmation.text)
    }
}

// MARK: Approval card

/// An approval whose agent has no row yet: "Codex wants to run", the command,
/// and Deny / Approve, with the same keys as a row.
struct ApprovalCard: View {
    let item: PendingApproval
    var island: IslandState?
    var autoFocus = true
    var covered = false

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: DroppyUI.Space.m) {
                AgentToolTile(tool: request.agentType.displayName, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.f("%@ wants to run", request.agentType.shortName))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .allowsTightening(true)
                    Text(URL(fileURLWithPath: request.repoPath).lastPathComponent)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(request.repoPath)
                }
                Spacer(minLength: 0)
                AgentOrb(state: .waiting, size: 6)
                    .accessibilityHidden(true)
            }
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .modifier(ApprovalSurface())
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
    }
}

/// One of an approval's equal-width choices.
private struct ChoiceButton: View {
    enum Style { case allow, always, deny }
    let title: String
    let key: String
    let style: Style
    var enabled = true
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: DroppyUI.Space.xs + 1) {
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                // A small keycap, drawn once so the hint reads as a key and
                // never wraps or changes the button's height.
                Text(key)
                    .font(NotchType.caps(9.5))
                    .opacity(0.62)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 14, minHeight: 14)
                    .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background {
                let shape = RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                switch style {
                case .allow:
                    ZStack {
                        shape.fill(
                            LinearGradient(
                                colors: [AgentDisplayState.done.tint, AgentDisplayState.done.tint.opacity(0.84)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        shape.fill(
                            LinearGradient(
                                colors: [.white.opacity(hovering ? 0.28 : 0.18), .clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.45), .white.opacity(0.10)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                    }
                    .shadow(color: AgentDisplayState.done.tint.opacity(0.24), radius: 6, y: 2)
                case .always:
                    Color.clear.liquidGlassPill(in: shape, interactive: true, darkVeil: hovering ? 0.12 : 0.18)
                case .deny:
                    Color.clear.liquidGlassPill(in: shape, tint: DroppyUI.test, interactive: true, darkVeil: hovering ? 0.14 : 0.22)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint(spokenHint)
        .help(spokenHint)
    }

    /// The keycap is decorative; VoiceOver gets the action and what it does.
    private var spokenLabel: String {
        switch style {
        case .allow: return L10n.s("Approve")
        case .always: return L10n.s("Always allow")
        case .deny: return L10n.s("Deny")
        }
    }

    private var spokenHint: String {
        switch style {
        case .allow: return L10n.s("Allow this command")
        case .always: return L10n.s("Always allow this command in this project")
        case .deny: return L10n.s("Refuse this command")
        }
    }

    private var foreground: Color {
        switch style {
        case .allow: AgentInk.onBright
        case .always: DroppyUI.text.opacity(0.92)
        case .deny: DroppyUI.test
        }
    }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let clamped = (interval.isFinite && interval > 0) ? min(interval, Double(Int32.max - 1)) : 0
    let total = Int(clamped)
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}

/// A row's time: "<1m", "4m", "1h 5m", "2d" while working; "4m ago" once it
/// finished. Minutes only, so the text changes at most once a minute.
func agentShortElapsed(_ interval: TimeInterval, finished: Bool) -> String {
    let clamped = (interval.isFinite && interval > 0) ? min(interval, Double(Int32.max - 1)) : 0
    let total = Int(clamped)
    if total < 60 { return finished ? L10n.s("just now") : "<1m" }
    let text = total < 3600 ? "\(total / 60)m"
        : total < 86400 ? "\(total / 3600)h \((total % 3600) / 60)m"
        : "\(total / 86400)d"
    return finished ? L10n.f("%@ ago", text) : text
}

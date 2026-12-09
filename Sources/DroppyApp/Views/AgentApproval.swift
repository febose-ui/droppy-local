import SwiftUI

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
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .background {
            RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                .fill(LinearGradient(colors: [DroppyUI.amber.opacity(0.14), DroppyUI.amber.opacity(0.05)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            if let rule = item.proposedRule {
                Button(L10n.f("Always allow \u{201C}%@\u{201D}", rule.label)) { hub.decide(item.id, .alwaysAllow) }
            }
        }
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
            .help(request.command)
    }
}

/// Deny, Always (when a safe rule exists), and Approve.
private struct ApprovalChoices: View {
    let item: PendingApproval
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            ChoiceButton(title: L10n.s("Deny"), key: "esc", style: .deny) { hub.decide(item.id, .deny) }
            if let rule = item.proposedRule {
                ChoiceButton(title: L10n.s("Always"), key: "\u{21E7}\u{21B5}", style: .always) { hub.decide(item.id, .alwaysAllow) }
                    .help(L10n.f("Always allow \u{201C}%@\u{201D} in this repo", rule.label))
            }
            ChoiceButton(title: L10n.s("Approve"), key: "\u{21B5}", style: .allow) { hub.decide(item.id, .allow) }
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

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.amber.opacity(focused ? 0.7 : 0.3), lineWidth: 1)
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
                .font(DroppyUI.bodyFont(.semibold))
            Text(confirmation.text)
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 26)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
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
                    Text(URL(fileURLWithPath: request.repoPath).lastPathComponent)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: 0)
                AgentOrb(state: .waiting, size: 6)
            }
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .background {
            RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                .fill(LinearGradient(colors: [DroppyUI.amber.opacity(0.14), DroppyUI.amber.opacity(0.05)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
    }
}

/// One of an approval's equal-width choices.
private struct ChoiceButton: View {
    enum Style { case allow, always, deny }
    let title: String
    let key: String
    let style: Style
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DroppyUI.Space.xs + 1) {
                Text(title).font(DroppyUI.bodyFont(.semibold))
                Text(key).font(DroppyUI.captionFont(.medium)).opacity(0.55)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(background.opacity(hovering ? 0.85 : 1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(spokenLabel)
        .accessibilityHint(spokenHint)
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
        case .deny: DroppyUI.danger
        }
    }

    private var background: Color {
        switch style {
        case .allow: AgentDisplayState.done.tint
        case .always: DroppyUI.cardRaised
        case .deny: DroppyUI.danger.opacity(0.14)
        }
    }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}

/// A row's time: "<1m", "4m", "1h 5m", "2d" while working; "4m ago" once it
/// finished. Minutes only, so the text changes at most once a minute.
func agentShortElapsed(_ interval: TimeInterval, finished: Bool) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return finished ? L10n.s("just now") : "<1m" }
    let text = total < 3600 ? "\(total / 60)m"
        : total < 86400 ? "\(total / 3600)h \((total % 3600) / 60)m"
        : "\(total / 86400)d"
    return finished ? L10n.f("%@ ago", text) : text
}

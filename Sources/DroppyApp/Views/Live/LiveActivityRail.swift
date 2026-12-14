import SwiftUI

/// The closed pill's Live Activity layout: one primary seat (icon and short
/// title) and at most three compact side pills. It sizes itself to its content
/// so the pill's `HugWidth` measurement and width budget stay intact.
struct LiveActivityRail: View {
    let activities: [LiveActivityCenter.Activity]

    var body: some View {
        HStack(spacing: 4) {
            if let primary = activities.first {
                LiveActivityPrimaryPill(activity: primary, hasSidePills: activities.count > 1)
            }
            ForEach(Array(activities.dropFirst().prefix(3))) { activity in
                LiveActivitySidePill(activity: activity)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct LiveActivityPrimaryPill: View {
    let activity: LiveActivityCenter.Activity
    let hasSidePills: Bool

    /// With side pills beside it the title gives way first; on its own it may
    /// use most of the wing. Both stay inside the pill's measured width cap.
    private var titleWidth: CGFloat { hasSidePills ? 58 : 104 }

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if let tool = activity.tool {
                    AgentToolTile(tool: tool, size: 14)
                } else {
                    Image(systemName: activity.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(hex: activity.tint))
                        .frame(width: 14, height: 14)
                }
            }
            // Keep the icon at its drawn size; the title is the part that
            // truncates when the wing runs out of room.
            .fixedSize()

            Text(activity.title)
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: titleWidth, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .help(activity.title)
    }
}

private struct LiveActivitySidePill: View {
    let activity: LiveActivityCenter.Activity

    var body: some View {
        Group {
            if let tool = activity.tool {
                AgentToolTile(tool: tool, size: 11)
            } else {
                Image(systemName: activity.symbol)
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(Color(hex: activity.tint))
            }
        }
        .frame(width: 13, height: 13)
        .notchSurface(tint: Color(hex: activity.tint), corner: 5)
        // A side pill is a glanceable confirmation, not a control: one
        // announcement per card, with the full title in the tooltip.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .help(activity.title)
    }
}

/// The action button on an activity card. Rendered only for a public action;
/// a card with no action states its limit in `detail` instead.
struct LiveActivityActionButton: View {
    let action: ActivityAction

    var body: some View {
        Button {
            switch action {
            case .eject(let volume):
                LiveActivityCenter.shared.eject(volume)
            case .openSettings:
                NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
            case .stopScreenRecording:
                LiveActivityCenter.shared.stopScreenRecording()
            }
        } label: {
            Text(label)
                .font(DroppyUI.captionFont(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(height: 16)
                .background(.white.opacity(0.18), in: Capsule())
                // The capsule stays 16 pt tall, but the click target is the
                // full height of the closed pill's side wing.
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private var label: String { action.localizedLabel }
}

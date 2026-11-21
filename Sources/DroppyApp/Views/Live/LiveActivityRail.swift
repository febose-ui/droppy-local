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

    var body: some View {
        HStack(spacing: 4) {
            if let tool = activity.tool {
                AgentToolTile(tool: tool, size: 14)
            } else {
                Image(systemName: activity.symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(hex: activity.tint))
                    .frame(width: 14, height: 14)
            }
            Text(activity.title)
                .font(DroppyUI.font(9, .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .frame(maxWidth: hasSidePills ? 58 : 104, alignment: .leading)
                .fixedSize(horizontal: activity.tool != nil, vertical: false)
        }
        .accessibilityLabel(activity.title)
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
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Color(hex: activity.tint))
            }
        }
        .frame(width: 13, height: 13)
        .notchSurface(tint: Color(hex: activity.tint), corner: 5)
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
                .font(DroppyUI.font(9, .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(height: 16)
                .background(.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }

    private var label: String {
        switch action {
        case .eject: return "Eject"
        case .openSettings: return "Settings"
        case .stopScreenRecording: return "Stop"
        }
    }
}

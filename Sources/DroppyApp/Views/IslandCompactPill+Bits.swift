import SwiftUI

/// Compact-pill support types: the hug-width layout, live-activity detail,
/// working-agent icons and the lesson progress dot. Split from the pill body.
struct HugWidth: Layout {
    var cap: CGFloat
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let inner = ProposedViewSize(width: cap, height: proposal.height)
        return subviews.reduce(.zero) { size, view in
            let fit = view.sizeThatFits(inner)
            return CGSize(width: max(size.width, fit.width), height: max(size.height, fit.height))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inner = ProposedViewSize(width: cap, height: proposal.height)
        for view in subviews {
            let fit = view.sizeThatFits(inner)
            let leading = alignment == .trailing ? bounds.maxX - fit.width : bounds.minX
            view.place(at: CGPoint(x: leading, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: fit.width, height: proposal.height))
        }
    }
}

/// The right-hand side of a Live Activity on the closed notch.
struct LiveActivityDetail: View {
    let activity: LiveActivityCenter.Activity

    var body: some View {
        if let action = activity.action {
            HStack(spacing: 5) {
                if let detail = activity.detail {
                    Text(detail)
                        .font(DroppyUI.captionFont(.medium))
                        .foregroundStyle(DroppyUI.whiteForeground(0.7))
                        .lineLimit(1)
                }
                LiveActivityActionButton(action: action)
            }
        } else if let level = activity.level {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: proxy.size.width * level)
                }
            }
            .frame(width: 56, height: 4)
        } else if let volume = activity.ejectVolume {
            Button { LiveActivityCenter.shared.eject(volume) } label: {
                Text(L10n.s("Eject"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .frame(height: 16)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        } else if let detail = activity.detail {
            Text(detail)
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(0.7))
                .lineLimit(1)
        }
    }
}

/// Up to three working agents' app icons side by side, so the closed pill
/// shows who is working at a glance.
struct WorkingAgentIcons: View {
    let tools: [AgentSession.Tool]
    var size: CGFloat = 15

    var body: some View {
        let shown = Array(tools.prefix(3))
        HStack(spacing: 3) {
            if shown.isEmpty {
                MoodOrb(mood: .working, size: 8).frame(width: 15, height: 15)
            }
            ForEach(shown, id: \.self) { tool in
                AgentToolTile(tool: tool.rawValue, size: size)
            }
        }
        .fixedSize()
        .accessibilityLabel(tools.map(\.rawValue).joined(separator: ", "))
    }
}

/// The subject's dot on the pill. During a lesson a ring around it fills as
/// the lesson runs, so how far through you are reads at a glance.
struct LessonProgressDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    /// 0…1 through the current lesson; nil when the entry is still to come.
    let progress: Double?

    var body: some View {
        ZStack {
            if let progress {
                Circle().stroke(color.opacity(0.25), lineWidth: 1.6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(ListMotion.animation(.easeOut(duration: 0.6), reduceMotion: reduceMotion), value: progress)
            }
            Circle()
                .fill(color)
                .frame(width: progress == nil ? 5 : 3.5, height: progress == nil ? 5 : 3.5)
                .shadow(color: color.opacity(0.8), radius: 3)
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }
}

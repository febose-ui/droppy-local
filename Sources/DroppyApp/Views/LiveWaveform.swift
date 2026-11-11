import SwiftUI

/// Animated purple equaliser shown in the notch while media plays.
struct LiveWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let heights: [CGFloat] = [1.0, 0.45, 0.8, 0.3, 0.6]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(heights.indices, id: \.self) { index in
                    let phase = sin(time * 6 + Double(index) * 1.3) * 0.5 + 0.5
                    Capsule()
                        .fill(LinearGradient(colors: [.purple, .pink], startPoint: .top, endPoint: .bottom))
                        .frame(width: 2, height: 4 + 10 * heights[index] * CGFloat(phase))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

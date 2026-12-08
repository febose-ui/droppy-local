import SwiftUI

public struct DroppyRulerSlider: View {
    @Binding var value: Double // e.g. 0 to 100 for volume, or minutes (1 to 120) for timer
    var range: ClosedRange<Double> = 0...100
    var step: Double = 1.0
    var majorStep: Double = 10.0
    var tintColor: Color = Color.green // overridden cleanly in init via DroppyUI.doneGreen
    var isMutedStyle: Bool = false
    var showsReadout: Bool = true
    var formatReadout: ((Double) -> String)?

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging: Bool = false

    public init(
        value: Binding<Double>,
        range: ClosedRange<Double> = 0...100,
        step: Double = 1.0,
        majorStep: Double = 10.0,
        tintColor: Color? = nil,
        isMutedStyle: Bool = false,
        showsReadout: Bool = true,
        formatReadout: ((Double) -> String)? = nil
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.majorStep = majorStep
        self.tintColor = tintColor ?? DroppyUI.doneGreen
        self.isMutedStyle = isMutedStyle
        self.showsReadout = showsReadout
        self.formatReadout = formatReadout
    }

    private var activeColor: Color {
        if isMutedStyle || value <= range.lowerBound {
            return DroppyUI.dangerStrong // Red
        }
        return tintColor
    }

    public var body: some View {
        HStack(spacing: 12) {
            // Left icon (if volume)
            if range == 0...100 {
                Image(systemName: (value <= 0 || isMutedStyle) ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(activeColor)
                    .frame(width: 20)
            }

            // Ruler area
            GeometryReader { geo in
                let width = geo.size.width
                let clampedValue = min(range.upperBound, max(range.lowerBound, value))
                let normalized = (clampedValue - range.lowerBound) / (range.upperBound - range.lowerBound)
                let pointerX = width * CGFloat(normalized)

                ZStack(alignment: .bottom) {
                    // Background tick marks
                    HStack(alignment: .bottom, spacing: 0) {
                        let totalTicks = Int((range.upperBound - range.lowerBound) / step)
                        let tickSpacing = totalTicks > 0 ? (width / CGFloat(totalTicks)) : 4.0

                        ForEach(0...totalTicks, id: \.self) { i in
                            let tickVal = range.lowerBound + Double(i) * step
                            let isMajor = (Int(tickVal) % Int(majorStep) == 0)
                            // The end columns sit half outside the faded edges, so
                            // their labels showed as clipped stubs; the readout
                            // already gives the exact value.
                            let isEnd = i == 0 || i == totalTicks
                            let isVisibleNumber = isMajor && !isEnd && (i % 2 == 0 || totalTicks <= 20)

                            VStack(spacing: 3) {
                                if isVisibleNumber {
                                    Text("\(Int(tickVal))")
                                        .font(.system(size: DroppyUI.TypeScale.micro, weight: .semibold, design: .rounded))
                                        .foregroundStyle(activeColor.opacity(0.75))
                                        // The pointer stands over this row; hide the
                                        // number it would cut through.
                                        .opacity(abs(tickVal - clampedValue) < majorStep * 0.35 ? 0 : 1)
                                        // Ticks are narrower than "100"; let the label
                                        // overflow its column instead of wrapping digits.
                                        .fixedSize()
                                        .frame(width: max(1, tickSpacing), height: 10)
                                } else {
                                    Spacer().frame(height: 10)
                                }

                                Capsule()
                                    .fill(activeColor.opacity(isMajor ? 0.9 : 0.45))
                                    .frame(width: isMajor ? 1.5 : 1, height: isMajor ? 14 : 9)
                            }
                            .frame(width: max(1, tickSpacing))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.88),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                    // Center pointer indicator
                    VStack(spacing: 2) {
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2, height: 18)

                        // Pointer triangle
                        Image(systemName: "triangle.fill")
                            .font(DroppyUI.font(.micro))
                            .foregroundStyle(activeColor)
                            .rotationEffect(.degrees(0))
                    }
                    .position(x: pointerX, y: geo.size.height - 11)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let fraction = max(0, min(1, gesture.location.x / width))
                            let rawVal = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
                            let steppedVal = (rawVal / step).rounded() * step
                            value = min(range.upperBound, max(range.lowerBound, steppedVal))
                        }
                )
            }
            .frame(height: 38)

            // Right readout
            if showsReadout {
                if let formatReadout {
                    Text(formatReadout(value))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(activeColor)
                        .frame(minWidth: 32, alignment: .trailing)
                } else if value <= range.lowerBound || isMutedStyle {
                    Text(L10n.s("Off"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(activeColor)
                        .frame(minWidth: 32, alignment: .trailing)
                } else {
                    Text("\(Int(value))")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(activeColor)
                        .frame(minWidth: 32, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                // A recessed pane of the island's glass, not an opaque slab
                // sitting on it: dim enough for the ticks, the desktop still
                // shows through.
                .fill(Color.black.opacity(0.26))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                )
        )
        // The ruler is drawn from shapes, so VoiceOver needs the whole control
        // exposed as one adjustable element with a spoken value.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(range == 0...100 ? L10n.s("Volume") : L10n.s("Value"))
        .accessibilityValue(formatReadout?(value) ?? (range == 0...100 ? L10n.f("%lld percent", Int(value)) : "\(Int(value))"))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? step : -step
            value = min(range.upperBound, max(range.lowerBound, value + delta))
        }
    }
}

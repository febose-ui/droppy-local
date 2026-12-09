import Combine
import SwiftUI

/// A detected call, its provider and elapsed time, and the controls this build
/// can honestly offer. Buttons are the only way a control runs; unavailable
/// ones say so instead of pretending to be a switch.
struct CallCard: View {
    let session: CallSession
    var executor: CallControlExecutor = CallControlExecutor()

    /// Pins elapsed time for snapshots so a render is deterministic.
    var previewNow: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var now = Date()
    @State private var lastResult: CallControlResult?
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: 10) {
                Image(systemName: session.provider.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DroppyUI.accent)
                    .frame(width: 30, height: 30)
                    .background(DroppyUI.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(session.providerName)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                }

                Spacer(minLength: 6)

                Text(Self.clock(session.elapsed(now: displayNow)))
                    .font(DroppyUI.number(12))
                    .foregroundStyle(DroppyUI.text)
                    .monospacedDigit()
                    .accessibilityLabel(L10n.f("Call length %@", Self.clock(session.elapsed(now: displayNow))))
            }

            HStack(spacing: DroppyUI.Space.s) {
                ForEach(CallControl.allCases, id: \.self) { control in
                    controlButton(control)
                }
            }

            if let lastResult {
                Text(lastResult.statusLine)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(2)
                    .transition(.opacity)
            }
        }
        .padding(12)
        .notchSurface()
        .onReceive(ticker) { now = $0 }
    }

    private var displayNow: Date { previewNow ?? now }

    @ViewBuilder
    private func controlButton(_ control: CallControl) -> some View {
        let availability = session.capabilities.availability(for: control)
        let unavailable = availability.unavailableReason

        Button {
            // The only side-effecting path in this module.
            withAnimation(DroppyUI.Motion.adaptive(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                lastResult = executor.perform(control, on: session)
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: control.symbolName)
                    .font(.system(size: 13, weight: .medium))
                Text(control.label)
                    .font(DroppyUI.captionFont(.semibold))
                if unavailable != nil {
                    Text(L10n.s("Not controllable"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(DroppyUI.text)
            .background {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .fill(Color.white.opacity(unavailable == nil ? 0.08 : 0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
            .opacity(unavailable == nil ? 1 : 0.55)
        }
        .buttonStyle(DroppyPressStyle())
        .help(unavailable.map { "\(CallControlMap.notControllable) — \($0)" } ?? L10n.f("%@ (default shortcut)", control.label))
        .accessibilityLabel(unavailable.map { "\(control.label), \(CallControlMap.notControllable): \($0)" } ?? control.label)
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Fixture

extension CallCard {
    /// Deterministic fixture for offscreen snapshot renders. No live app, no
    /// permission and no script runner is touched.
    static func fixture(
        provider: CallProvider = .zoom,
        title: String? = nil,
        elapsed: TimeInterval = 354,
        target: String? = nil
    ) -> CallCard {
        let capabilities = CallControlMap.capabilities(for: provider)
        let reference = Date(timeIntervalSince1970: 1_700_000_000)
        let session = CallSession(
            provider: provider,
            title: title ?? L10n.f("%@ meeting", provider.displayName),
            targetProcess: target ?? capabilities.defaultTarget ?? provider.displayName,
            startedAt: reference.addingTimeInterval(-elapsed),
            capabilities: capabilities
        )
        return CallCard(session: session, previewNow: reference)
    }
}

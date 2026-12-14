import AppKit
import SwiftUI

/// A small, lazy panel that hosts the live call card. It is built only while
/// open, so an idle meeting view does not keep a timer and a SwiftUI tree alive.
@MainActor
final class CallPanelController {
    static let shared = CallPanelController()

    private let panel = LazyContentPanel()

    func show() {
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isFloatingPanel = true
        // Set the level after isFloatingPanel, which otherwise resets it.
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.makeContent = { [weak self] in
            let host = NSHostingView(rootView: CallPanelView { self?.hide() })
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 260)
            return host
        }
        panel.setContentSize(NSSize(width: 320, height: 260))
        panel.center()
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}

private struct CallPanelView: View {
    @ObservedObject private var monitor = CallMonitor.shared
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            if let call = monitor.currentCall {
                CallCard(session: call)
            } else {
                VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                    CapsText(L10n.s("MEETINGS"), tint: DroppyUI.textTertiary, size: 9.5)
                    Text(L10n.s("No call detected"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("A Zoom, Teams or browser Meet call shows here with the controls that can be driven."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            HStack {
                Spacer()
                Button(L10n.s("Close"), action: close)
                    .buttonStyle(DroppyPressStyle())
            }
        }
        .padding(DroppyUI.Space.m)
        .frame(width: 320, height: 260)
        .background(DroppyUI.window, in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
    }
}

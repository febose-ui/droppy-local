import AppKit
import SwiftUI

/// The notch-side approval gate for MCP writes. Nothing is written until the
/// owner clicks Allow; a second request replaces a pending one, which is
/// denied so no caller is left waiting for an answer that will never come.
@MainActor
final class MCPApprovalController {
    static let shared = MCPApprovalController()

    private let panel = LazyContentPanel()
    private var completion: (@Sendable (Bool) -> Void)?
    private var pending: String?

    /// Test-visible ownership state: the text waiting for the owner's answer.
    var pendingDescription: String? { pending }

    /// Replaces any older pending request (denying it) and stores the new
    /// completion. Kept separate from panel presentation so the ownership
    /// rules are testable without ordering a window onto the real screen.
    func prepare(_ description: String, completion: @escaping @Sendable (Bool) -> Void) {
        finish(false)
        self.completion = completion
        self.pending = description
    }

    func ask(_ description: String, completion: @escaping @Sendable (Bool) -> Void) {
        prepare(description, completion: completion)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.makeContent = { [weak self] in
            let host = NSHostingView(rootView: MCPApprovalView(description: description) { allowed in
                self?.finish(allowed)
            })
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 150)
            return host
        }
        panel.setContentSize(NSSize(width: 320, height: 150))
        panel.center()
        panel.orderFrontRegardless()
    }

    func finish(_ allowed: Bool) {
        panel.orderOut(nil)
        let answer = completion
        completion = nil
        pending = nil
        answer?(allowed)
    }
}

private struct MCPApprovalView: View {
    let description: String
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            CapsText(L10n.s("MCP WRITE REQUEST"), tint: DroppyUI.amber, size: 9.5)
            Text(description.isEmpty ? L10n.s("A connected tool wants to change something in Droppy Local.") : description)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.text)
                .lineLimit(3)
            HStack {
                Button(L10n.s("Deny")) { answer(false) }
                    .buttonStyle(DroppyPressStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.s("Allow")) { answer(true) }
                    .buttonStyle(DroppyPressStyle())
            }
        }
        .padding(DroppyUI.Space.m)
        .frame(width: 320, height: 150)
        .background(DroppyUI.window, in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
    }
}

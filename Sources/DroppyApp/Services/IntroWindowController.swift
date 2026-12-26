import AppKit
import SwiftUI

/// First-run persistence. The key predates the richer introduction, so existing
/// installs do not see the welcome panel again after updating.
enum IntroCenter {
    static let shownKey = "didShowIntro"

    static func shouldShow(defaults: UserDefaults = .droppy) -> Bool {
        !defaults.bool(forKey: shownKey)
    }

    static func markShown(defaults: UserDefaults = .droppy) {
        defaults.set(true, forKey: shownKey)
    }
}

struct IntroRow: Equatable {
    let symbol: String
    let title: String
    let detail: String
}

/// The concise map a new user needs before the island starts feeling invisible.
enum IntroContent {
    static var rows: [IntroRow] {
        [
            IntroRow(symbol: "hand.tap.fill", title: L10n.s("Open the island"), detail: L10n.s("Hover the notch, use its shortcut, or open it from the menu bar or Dock.")),
            IntroRow(symbol: "doc.on.clipboard", title: L10n.s("Files and clipboard"), detail: L10n.s("Drop files on the notch to keep them close, then swipe to Clips for recent text, images and files.")),
            IntroRow(symbol: "hand.draw", title: L10n.s("Shake for a Basket"), detail: L10n.s("Shake while dragging files to call a small basket that follows your workflow.")),
            IntroRow(symbol: "bolt.fill", title: L10n.s("Pulse quick actions"), detail: L10n.s("Use the Pulse shortcut to find apps, files and actions without opening the island.")),
            IntroRow(symbol: "gearshape", title: L10n.s("Settings and permissions"), detail: L10n.s("Open Settings from the Droppy menu-bar item or the app menu. Permissions and visibility live there.")),
        ]
    }

    static var privacyNote: String {
        L10n.s("Everything stays on this Mac unless you turn on iCloud clipboard sync or lyrics lookup.")
    }
}

struct IntroView: View {
    let openIsland: () -> Void
    let openSettings: () -> Void
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                if let icon = DropletArtwork.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 52, height: 52)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.s("Welcome to Droppy Local"))
                        .font(DroppyUI.font(22, .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Your island for files, clipboard, agents and music."))
                        .font(DroppyUI.font(12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 13) {
                ForEach(IntroContent.rows, id: \.title) { row in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: row.symbol)
                            .font(DroppyUI.font(14, .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(DroppyUI.font(12, .semibold))
                            Text(row.detail)
                                .font(DroppyUI.font(10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Text(IntroContent.privacyNote)
                .font(DroppyUI.font(10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack {
                Button(L10n.s("Settings…"), action: openSettings)
                Spacer()
                Button(L10n.s("Open the island"), action: openIsland)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 500)
        .frame(minHeight: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DroppyUI.updateTypeScale(dynamicTypeSize)
        }
        .onChange(of: dynamicTypeSize) { _, size in
            DroppyUI.updateTypeScale(size)
        }
        .background {
            Button("") { (onDismiss ?? openIsland)() }
                .buttonStyle(.plain)
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .keyboardShortcut(.cancelAction)
                .accessibilityHidden(true)
        }
        .onExitCommand {
            (onDismiss ?? openIsland)()
        }
    }
}

@MainActor
final class IntroWindowController: NSObject, NSWindowDelegate {
    static let shared = IntroWindowController()
    private var panel: NSPanel?

    /// Builds the panel without ordering it onto the screen. Tests use this
    /// seam to close the real object graph without materialising a visible
    /// first-run window on a shared host.
    @discardableResult
    func prepare(openIsland: @escaping () -> Void, openSettings: @escaping () -> Void) -> NSPanel {
        let content = IntroView(
            openIsland: { [weak self] in
                self?.panel?.close()
                openIsland()
            },
            openSettings: { [weak self] in
                self?.panel?.close()
                openSettings()
            },
            onDismiss: { [weak self] in
                self?.panel?.close()
            }
        )
        let panel: NSPanel
        if let existing = self.panel {
            panel = existing
        } else {
            panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 460),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L10n.s("Welcome")
            panel.isFloatingPanel = true
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            self.panel = panel
        }
        let hosting = NSHostingView(rootView: content)
        panel.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        panel.setContentSize(NSSize(width: 500, height: max(460, ceil(hosting.fittingSize.height))))
        return panel
    }

    func show(openIsland: @escaping () -> Void, openSettings: @escaping () -> Void) {
        let panel = prepare(openIsland: openIsland, openSettings: openSettings)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        // The introduction is a transient owner, not a process-lifetime
        // surface. Dropping the hosting tree lets the window, SwiftUI state
        // and closures leave memory instead of surviving every close.
        let closing = panel
        panel = nil
        closing?.delegate = nil
        closing?.contentView = nil
    }
}

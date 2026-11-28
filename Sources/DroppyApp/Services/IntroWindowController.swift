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
                        .font(.system(size: 22, weight: .bold))
                    Text(L10n.s("Your island for files, clipboard, agents and music."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 13) {
                ForEach(IntroContent.rows, id: \.title) { row in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: row.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.system(size: 12, weight: .semibold))
                            Text(row.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Text(IntroContent.privacyNote)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(L10n.s("Settings…"), action: openSettings)
                Spacer()
                Button(L10n.s("Open the island"), action: openIsland)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 500, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

@MainActor
final class IntroWindowController {
    static let shared = IntroWindowController()
    private var panel: NSPanel?

    func show(openIsland: @escaping () -> Void, openSettings: @escaping () -> Void) {
        let content = IntroView(
            openIsland: { [weak self] in
                self?.panel?.close()
                openIsland()
            },
            openSettings: { [weak self] in
                self?.panel?.close()
                openSettings()
            }
        )
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 460),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L10n.s("Welcome")
            panel.isFloatingPanel = true
            panel.isReleasedWhenClosed = false
            self.panel = panel
        }
        panel?.contentView = NSHostingView(rootView: content)
        panel?.center()
        panel?.makeKeyAndOrderFront(nil)
    }
}

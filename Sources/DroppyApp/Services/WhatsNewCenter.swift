import AppKit
import SwiftUI

/// Version/update detection for the short post-update sheet.
enum WhatsNewCenter {
    static let seenKey = "settings.whatsNew.seenVersion"

    static func versionString(shortVersion: String?, build: String?) -> String {
        "\(shortVersion ?? "1.0")+\(build ?? "1")"
    }

    static func shouldShow(current: String, seen: String?) -> Bool {
        !current.isEmpty && seen != current
    }

    static func markSeen(_ current: String, defaults: UserDefaults = .droppy) {
        defaults.set(current, forKey: seenKey)
    }
}

@MainActor
final class WhatsNewWindowController {
    static let shared = WhatsNewWindowController()
    private var panel: NSPanel?

    func showIfNeeded() {
        let version = currentVersion()
        guard WhatsNewCenter.shouldShow(current: version, seen: UserDefaults.droppy.string(forKey: WhatsNewCenter.seenKey)) else { return }
        show(version: version)
    }

    func showCurrentVersion() {
        show(version: currentVersion())
    }

    private func currentVersion() -> String {
        WhatsNewCenter.versionString(
            shortVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    func show(version: String) {
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L10n.s("What’s New")
            panel.isFloatingPanel = true
            panel.contentView = NSHostingView(rootView: WhatsNewView(version: version, close: { [weak self] in
                WhatsNewCenter.markSeen(version)
                self?.panel?.close()
            }))
            self.panel = panel
        }
        panel?.center()
        panel?.makeKeyAndOrderFront(nil)
    }
}

struct WhatsNewView: View {
    let version: String
    let close: () -> Void

    private let entries: [(String, String)] = [
        ("sparkles", "Motion polish and two-sided Live Activities"),
        ("tray.full", "Multi-select tray actions, Zip/Unzip/Pack and local share links"),
        ("hand.draw", "Music → Files → Clipboard swipe navigation"),
        ("lock.display", "Lock-style Now Playing with synced lyrics"),
        ("arrow.uturn.backward", "Undo for clearing tray and clipboard"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.s("What’s new in Droppy Local"))
                .font(.system(size: 20, weight: .bold))
            Text(version)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(entries, id: \.1) { symbol, text in
                    Label(text, systemImage: symbol)
                        .font(.system(size: 11, weight: .medium))
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button(L10n.s("Continue"), action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380, height: 300)
    }
}

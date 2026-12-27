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
final class WhatsNewWindowController: NSObject, NSWindowDelegate {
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

    /// Builds the panel without ordering it onscreen; the close path is then
    /// testable as a real window-owner lifecycle rather than a visible flash.
    @discardableResult
    func prepare(version: String) -> NSPanel {
        let panel: NSPanel
        if let existing = self.panel {
            panel = existing
        } else {
            panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L10n.s("What’s New")
            panel.isFloatingPanel = true
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            self.panel = panel
        }
        let hosting = NSHostingView(rootView: WhatsNewView(version: version, close: { [weak self] in
            WhatsNewCenter.markSeen(version)
            self?.panel?.close()
        }))
        panel.contentView = hosting
        // The view grows with Dynamic Type (fixed fonts used to make that
        // impossible); a fixed 300pt window would clip scaled content, so
        // the panel takes the size the content actually needs.
        panel.setContentSize(hosting.fittingSize)
        return panel
    }

    func show(version: String) {
        let panel = prepare(version: version)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        let closing = panel
        panel = nil
        closing?.delegate = nil
        closing?.contentView = nil
    }
}

struct WhatsNewView: View {
    let version: String
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    private var isDark: Bool { colorScheme == .dark }
    private var flat: Bool { reduceTransparency || snapshotReduceTransparency }

    private var entries: [(String, String)] {
        [
            ("sparkles", L10n.s("Motion polish and two-sided Live Activities")),
            ("tray.full", L10n.s("Multi-select tray actions, Zip/Unzip/Pack and local share links")),
            ("hand.draw", L10n.s("Music → Files → Clipboard swipe navigation")),
            ("lock.display", L10n.s("Lock-style Now Playing with synced lyrics")),
            ("arrow.uturn.backward", L10n.s("Undo for clearing tray and clipboard")),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.s("What’s new in Droppy Local"))
                    .font(DroppyUI.font(20, .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(version)
                    .font(DroppyUI.font(10, .semibold).monospacedDigit())
                    .foregroundStyle(isDark ? DroppyUI.textSecondary : .secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background {
                        if isDark {
                            Color.clear.liquidGlassPill(in: Capsule(), tint: DroppyUI.accent, interactive: false, darkVeil: 0.20)
                        } else {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.12))
                                .overlay { Capsule().strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.7) }
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(entries, id: \.1) { symbol, text in
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: symbol)
                            .font(DroppyUI.font(12, .semibold))
                            .foregroundStyle(isDark ? DroppyUI.accent : Color.accentColor)
                            .frame(width: 26, height: 26)
                            .background {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill((isDark ? DroppyUI.accent : Color.accentColor).opacity(isDark ? 0.16 : 0.12))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder((isDark ? DroppyUI.accent : Color.accentColor).opacity(0.26), lineWidth: 0.7)
                                    }
                            }
                            .accessibilityHidden(true)
                        Text(text)
                            .font(DroppyUI.font(11.5, .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        if isDark {
                            Color.clear.notchSurface(corner: 11)
                        } else {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(flat ? 1 : 0.72))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
                                }
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            HStack {
                Spacer()
                Button(action: close) {
                    Text(L10n.s("Continue"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .frame(height: 32)
                        .contentShape(Capsule())
                }
                .background {
                    if isDark {
                        Color.clear.liquidGlassPill(in: Capsule(), tint: DroppyUI.accent, interactive: true, darkVeil: 0.14)
                    } else {
                        Capsule()
                            .fill(Color.accentColor)
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                            }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Continue"))
            }
        }
        .padding(20)
        .frame(width: 380)
        .frame(minHeight: 300)
        .background {
            if isDark {
                LiquidGlassPanelSurface(
                    cornerRadius: 0,
                    tint: DroppyUI.accent,
                    veilOpacity: 0.64,
                    opaqueFill: DroppyUI.window
                )
            } else if flat {
                Color(nsColor: .windowBackgroundColor)
            } else {
                ZStack {
                    GlassBackdrop(cornerRadius: 0)
                    Color(nsColor: .windowBackgroundColor).opacity(0.78)
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.08), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
        }
    }
}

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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    private var isDark: Bool { colorScheme == .dark }
    private var flat: Bool { reduceTransparency || snapshotReduceTransparency }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                if let icon = DropletArtwork.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 46, height: 46)
                        .shadow(color: DroppyUI.accent.opacity(isDark ? 0.42 : 0.24), radius: 10, y: 3)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.s("Welcome to Droppy Local"))
                        .font(DroppyUI.font(20, .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Your island for files, clipboard, agents and music."))
                        .font(DroppyUI.font(11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(IntroContent.rows, id: \.title) { row in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: row.symbol)
                            .font(DroppyUI.font(12.5, .semibold))
                            .foregroundStyle(isDark ? DroppyUI.accent : Color.accentColor)
                            .frame(width: 26, height: 26)
                            .background {
                                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                    .fill((isDark ? DroppyUI.accent : Color.accentColor).opacity(isDark ? 0.18 : 0.12))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                            .strokeBorder((isDark ? DroppyUI.accent : Color.accentColor).opacity(0.28), lineWidth: 0.7)
                                    }
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(row.title)
                                .font(DroppyUI.font(11.5, .semibold))
                            Text(row.detail)
                                .font(DroppyUI.font(10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        if isDark {
                            Color.clear.notchSurface(corner: 10)
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(flat ? 1 : 0.72))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
                                }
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
                Button(action: openSettings) {
                    Text(L10n.s("Settings…"))
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(isDark ? DroppyUI.text : .primary)
                        .padding(.horizontal, 14)
                        .frame(height: 29)
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .background {
                    if isDark {
                        Color.clear.liquidGlassPill(in: Capsule(), interactive: true, darkVeil: 0.18)
                    } else {
                        Capsule()
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
                            .overlay { Capsule().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.75) }
                    }
                }
                Spacer()
                Button(action: openIsland) {
                    Text(L10n.s("Open the island"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 29)
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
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
            }
        }
        .padding(18)
        .frame(width: 500)
        .frame(minHeight: 460)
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

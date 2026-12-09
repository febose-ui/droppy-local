import AppKit
import SwiftUI

/// Settings card for opt-in browser tab playback. Consent is shown, never
/// requested: `BrowserAutomation.status` uses non-prompting introspection and
/// Open only reveals the System Settings pane. Both the installed list and the
/// statuses can be injected so a review or a test never touches a browser.
struct BrowserPlaybackSettings: View {
    var browsers: [BrowserTarget]?
    var statuses: [BrowserTarget: BrowserAutomationStatus]?

    static let automationURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    private var shownBrowsers: [BrowserTarget] {
        browsers ?? BrowserRegistry.installed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SCard {
                SToggleRow(L10n.s("Browser playback"), key: BrowserNowPlaying.enabledKey, on: false,
                           subtitle: L10n.s("Read a music tab's title in Safari or Brave"),
                           help: L10n.s("Best effort. Droppy reads the front tab's title and address only while that browser is frontmost, and only for the small allowlist of music sites. No playback controls, progress or artwork."))
                ForEach(shownBrowsers, id: \.bundleID) { browser in
                    let state = status(for: browser)
                    SRow(title: browser.displayName,
                         subtitle: BrowserAutomationCopy.detail(for: state, browser: browser.displayName),
                         height: 52) {
                        HStack(spacing: 6) {
                            if BrowserAutomationCopy.needsSettingsAction(state) {
                                SSetUp(label: L10n.s("Open"), name: "\(browser.displayName) Automation", chevron: false) {
                                    NSWorkspace.shared.open(Self.automationURL)
                                }
                            }
                        }
                    }
                }
            }
            Text(L10n.s(BrowserAutomationCopy.footnote))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DroppyUI.Space.xxs)
        }
    }

    private func status(for browser: BrowserTarget) -> BrowserAutomationStatus {
        statuses?[browser] ?? BrowserAutomation.status(for: browser)
    }
}

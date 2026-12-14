import AppKit
import SwiftUI

/// Non-prompting Automation consent reads are cheap for the user but not for
/// the main thread: each browser is an Apple-events syscall. The Settings row
/// shows a checking state while this center reads them off-main, then keeps
/// the result for redraws. Revisiting the pane refreshes it in the background
/// at most once every ten seconds, so consent changes are picked up without
/// blocking frames or turning lazy scrolling into an Apple-events loop.
@MainActor
final class BrowserPlaybackStatusCenter: ObservableObject {
    static let shared = BrowserPlaybackStatusCenter()

    @Published private(set) var statuses: [BrowserTarget: BrowserAutomationStatus] = [:]
    @Published private(set) var isChecking = false

    private let probe: @Sendable (BrowserTarget) -> BrowserAutomationStatus
    private var inFlight = false
    private var lastRefresh: Date?

    init(probe: @escaping @Sendable (BrowserTarget) -> BrowserAutomationStatus = { browser in BrowserAutomation.status(for: browser) }) {
        self.probe = probe
    }

    func refresh(browsers: [BrowserTarget], force: Bool = false) {
        guard !inFlight else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 10 { return }
        inFlight = true
        isChecking = true
        lastRefresh = Date()
        let probe = self.probe
        Task { [weak self] in
            let result = await StructuredOffMain.immediate(priority: .utility) {
                var found: [BrowserTarget: BrowserAutomationStatus] = [:]
                for browser in browsers { found[browser] = probe(browser) }
                return found
            }
            guard let self else { return }
            self.statuses = result
            self.inFlight = false
            self.isChecking = false
        }
    }
}

/// Settings card for opt-in browser tab playback. Consent is shown, never
/// requested: `BrowserAutomation.status` uses non-prompting introspection and
/// Open only reveals the System Settings pane. Both the installed list and the
/// statuses can be injected so a review or a test never touches a browser.
struct BrowserPlaybackSettings: View {
    var browsers: [BrowserTarget]?
    var statuses: [BrowserTarget: BrowserAutomationStatus]?
    @ObservedObject private var center = BrowserPlaybackStatusCenter.shared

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
                         subtitle: state.map { BrowserAutomationCopy.detail(for: $0, browser: browser.displayName) } ?? L10n.s("Checking…"),
                         height: 52) {
                        HStack(spacing: 6) {
                            if let state {
                                if BrowserAutomationCopy.needsSettingsAction(state) {
                                    SSetUp(label: L10n.s("Open"), name: "\(browser.displayName) Automation", chevron: false) {
                                        NSWorkspace.shared.open(Self.automationURL)
                                    }
                                }
                            } else {
                                ProgressView().controlSize(.small)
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
        .onAppear {
            guard statuses == nil else { return }
            center.refresh(browsers: shownBrowsers)
        }
    }

    private func status(for browser: BrowserTarget) -> BrowserAutomationStatus? {
        if let statuses { return statuses[browser] ?? .unknown }
        return center.statuses[browser]
    }
}

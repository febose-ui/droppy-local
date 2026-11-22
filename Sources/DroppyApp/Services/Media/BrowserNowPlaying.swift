import AppKit
import Foundation

/// Best-effort now-playing from a browser's front tab. The source is only
/// consulted when the user has switched Browser playback on, and only for the
/// browser that is currently frontmost. A tab that is not a known player
/// yields nil, so the music page and pill stay exactly as they are.
///
/// Delivery has not been verified against a live browser on this Mac: doing so
/// would require granting Automation consent and scripting a running browser.
/// The parser, script text and gating are unit-tested; see
/// `docs/quality/pass3/feat-browser.md`.
@MainActor
final class BrowserNowPlaying {
    static let shared = BrowserNowPlaying()
    static let enabledKey = "settings.live.browserNowPlaying"

    typealias ScriptRunner = (String, @escaping @MainActor (String?) -> Void) -> Void

    private let enabledProvider: () -> Bool
    private let frontBundleIDProvider: () -> String?
    private let scriptRunner: ScriptRunner

    init(enabledProvider: (() -> Bool)? = nil,
         frontBundleIDProvider: (() -> String?)? = nil,
         scriptRunner: ScriptRunner? = nil) {
        self.enabledProvider = enabledProvider ?? { Self.enabled(in: UserDefaults.droppy) }
        self.frontBundleIDProvider = frontBundleIDProvider ?? {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
        self.scriptRunner = scriptRunner ?? { script, done in
            MediaScriptRunner.run(script) { done(try? $0.get()) }
        }
    }

    /// Reads the pure key without touching the live defaults domain in tests.
    static func enabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? false
    }

    var isEnabled: Bool { enabledProvider() }

    static func isBrowserSource(_ source: String) -> Bool {
        BrowserRegistry.target(forDisplayName: source) != nil
    }

    func probe(completion: @escaping @MainActor (BrowserMetadataParser.Candidate?) -> Void) {
        guard isEnabled, !AppRuntime.isIsolated else { completion(nil); return }
        guard let browser = BrowserRegistry.target(forBundleID: frontBundleIDProvider()) else {
            completion(nil)
            return
        }
        let script = BrowserMetadataParser.script(for: browser)
        scriptRunner(script) { output in
            guard let info = BrowserMetadataParser.parseTabOutput(output) else {
                completion(nil)
                return
            }
            completion(BrowserMetadataParser.candidate(from: info, browser: browser))
        }
    }
}

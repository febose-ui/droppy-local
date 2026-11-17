import Foundation

/// The 2026-11-17 evening audit of the three open Settings decisions.
///
/// `ComingLater` in ComingLater.swift is the older page-level marker kept for
/// the pinned wiring tests. It still labels the whole Audio Control page inert,
/// which stopped being true when both that page and the matching Droplet Store
/// sheet were switched to `AudioControlDetail`: its "Use" buttons really change
/// the system output through public Core Audio. This model is the authoritative
/// per-control state. It is additive, so nothing reading the older marker
/// breaks.
enum SettingsControlAudit {
    enum State: String, Equatable, Sendable {
        case works = "Works"
        case comingLater = "Coming later"
    }

    struct Control: Sendable {
        let id: String
        let state: State
        let reason: String
        let evidence: String
    }

    static let controls: [Control] = [
        Control(
            id: "lockScreen.controls",
            state: .comingLater,
            reason: "Drawing a player on the lock screen needs Apple's private SkyLight APIs, which this build deliberately avoids.",
            evidence: "SettingsLockAndShortcutsPanes.swift: SComingLaterNotice + disabled group; no reader for any lock.* key"
        ),
        Control(
            id: "lockScreen.toolbar",
            state: .comingLater,
            reason: "The toolbar switch wrote settings.lock.enabled, which no feature reads; it is now disabled and labelled Coming later.",
            evidence: "SettingsRootView.swift trailingToolbar .lockScreen case; SettingsKey declares no lock key"
        ),
        Control(
            id: "audioControl.systemOutput",
            state: .works,
            reason: "The 'Use' buttons switch the system default output through public Core Audio. The Settings page and the Droplet Store sheet share this one view, so they cannot disagree.",
            evidence: "DropletDetailSheet.swift AudioControlDetail -> AudioOutput.devices()/setDefault; used by SettingsDropletPanes.swift AudioControlPane"
        ),
        Control(
            id: "audioControl.perApp",
            state: .comingLater,
            reason: "Per-app volume sliders need a Core Audio process tap this build does not create; the detail says so instead of showing dead sliders.",
            evidence: "ComingLater.audioControl.detail; no process-tap API in the tree"
        ),
        Control(
            id: "wifiNetworkNames",
            state: .comingLater,
            reason: "Reading the SSID needs Location authorization and a usage string in Info.plist (outside this lane); the Wi-Fi on/off alert still works.",
            evidence: "LiveActivitiesPane.swift SRow with no action; SystemStatsService reports connection type only; Info.plist has no NSLocationWhenInUseUsageDescription"
        ),
    ]

    static func state(for id: String) -> State? {
        controls.first { $0.id == id }?.state
    }

    /// The Audio Control footnote must own up to the working part. A page that
    /// offers working output switching cannot also claim nothing works there.
    static var audioDetailAdmitsSystemOutputWorks: Bool {
        ComingLater.audioControl.detail.localizedCaseInsensitiveContains("system output")
            && ComingLater.audioControl.detail.localizedCaseInsensitiveContains("only")
    }
}

/// Pure, headless mapping for the Wi-Fi network-name row: no CoreLocation, no
/// prompt. This build has no reader, so the row uses `noReaderInThisBuild`. The
/// other cases pin the honest text for when a reader and the Info.plist
/// Location usage string exist and the owner accepts the prompt.
enum WiFiNameStatus {
    enum State: Sendable {
        case noReaderInThisBuild
        case needsLocationAccess
        case showingName(String)
    }

    static func text(for state: State) -> String {
        switch state {
        case .noReaderInThisBuild:
            return "Coming later — network names aren't read in this build"
        case .needsLocationAccess:
            return "Coming later — allow Location access to read the network name"
        case .showingName(let name):
            return name
        }
    }
}

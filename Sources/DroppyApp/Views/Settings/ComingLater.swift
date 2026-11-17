/// Settings features that are shown for parity with the recording but are not
/// backed by a reader in this build. The controls are kept (never deleted) and
/// routed as before; each surface carries a plain "Coming later" note so a
/// switch never pretends to drive something that does not exist yet.
///
/// The classification is kept here, away from the views, so the product
/// decision is testable without driving a window.
enum ComingLater {
    struct Notice {
        let title: String
        let detail: String
    }

    static let lockScreen = Notice(
        title: "Coming later",
        detail: "A lock-screen player needs Apple's private SkyLight APIs, which this build deliberately doesn't use. Nothing here draws on the lock screen yet; the controls are kept for a later build."
    )

    static let audioControl = Notice(
        title: "Coming later",
        detail: "Per-app volume sliders need Core Audio process taps that this build doesn't create. Only the system output can be changed today; these controls don't set any app's volume yet."
    )

    static let wifiNetworkNames = Notice(
        title: "Coming later",
        detail: "Reading the current network's name needs Location access and a reader this build doesn't have yet. The Wi-Fi on/off alert above still works; only the network name is missing."
    )

    /// The pages whose on-screen controls are inert until the feature ships.
    static let routesWithInertControls: Set<SettingsRoute> = [.lockScreen, .audioControl]

    /// A page-level note, if that page is one of the inert ones.
    static func notice(for route: SettingsRoute) -> Notice? {
        switch route {
        case .lockScreen: lockScreen
        case .audioControl: audioControl
        default: nil
        }
    }
}

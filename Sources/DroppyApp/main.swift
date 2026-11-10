import AppKit

MainActor.assumeIsolated {
    if SnapshotRenderer.runIfRequested() {
        exit(0)
    }
    if SettingsReview.runIfRequested() || ShelfReview.runIfRequested() || BasketReview.runIfRequested() || IslandReview.runIfRequested() {
        exit(0)
    }

    let application = NSApplication.shared
    let applicationDelegate = AppDelegate()

    application.setActivationPolicy(.accessory)
    application.delegate = applicationDelegate
    application.run()
}

import AppKit

MainActor.assumeIsolated {
    if SnapshotRenderer.runIfRequested() {
        exit(0)
    }
    if SettingsReview.runIfRequested() || ShelfReview.runIfRequested() || BasketReview.runIfRequested() || IslandReview.runIfRequested() {
        exit(0)
    }

    // Before anything reads a preference: bring this app's settings over from
    // the bundle id it used to share with the official app. The snapshot and
    // review modes above have already exited, so only a real launch imports.
    if Bundle.main.bundleIdentifier == AppIdentity.bundleID {
        AppIdentity.importLegacySettingsIfNeeded()
    }

    let application = NSApplication.shared
    let applicationDelegate = AppDelegate()

    application.setActivationPolicy(.accessory)
    application.delegate = applicationDelegate
    application.run()
}

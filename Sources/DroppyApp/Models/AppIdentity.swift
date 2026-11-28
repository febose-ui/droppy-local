import Foundation

/// This build's own identity. It used to carry the official app's bundle id,
/// which meant both apps read and wrote one preferences file.
enum AppIdentity {
    static let releaseVersion = "1.0.0"
    static let bundleID = "local.febose.droppy"
    static let displayName = "Droppy Local"
    /// The id this build used before 2026-11-10: the official app's.
    static let legacyBundleID = "app.getdroppy.desktop"
    static let importedKey = "identity.importedLegacySettings"

    /// Keys this app owns. The old domain is shared with the official app, so
    /// only these are carried over, never its own settings.
    static let ownedPrefixes = ["settings.", "shelf.", "basket.", "clipboard.", "focus", "island"]
    static let ownedKeys: Set<String> = [
        "accentHex", "homeworkDone.v1", "hoverToExpand", "launchAtLogin", "pinnedNoteID",
        "showPinnedNote", "soundEnabled", "stayAwakeEnabled", "stayAwakeDurationMinutes", "stayAwakeEndsAt", "restMinutes",
    ]

    static func owns(_ key: String) -> Bool {
        ownedKeys.contains(key) || ownedPrefixes.contains { key.hasPrefix($0) }
    }

    /// The first launch under the new id copies this app's settings out of the
    /// old shared domain. It only reads that domain, runs once, and never
    /// replaces a value the new domain already has.
    @discardableResult
    static func importLegacySettingsIfNeeded(
        into defaults: UserDefaults = .droppy,
        legacy: [String: Any]? = AppRuntime.isIsolated ? nil : UserDefaults.droppy.persistentDomain(forName: legacyBundleID)
    ) -> Int {
        guard !defaults.bool(forKey: importedKey) else { return 0 }
        defaults.set(true, forKey: importedKey)
        var copied = 0
        for (key, value) in legacy ?? [:] where owns(key) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            copied += 1
        }
        return copied
    }
}

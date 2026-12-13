import AppKit

/// All review state must be in a fresh, direct child of the system temp folder.
/// Invalid opt-in configuration fails before any app service is initialized.
struct IsolatedReviewConfiguration {
    let root: URL
    let id: UUID

    init(root: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory,
         environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let normalized = root.standardizedFileURL
        let temporary = temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let prefix = "DroppyReview-"
        guard normalized.lastPathComponent.hasPrefix(prefix),
              let id = UUID(uuidString: String(normalized.lastPathComponent.dropFirst(prefix.count))),
              normalized.deletingLastPathComponent().resolvingSymlinksInPath() == temporary,
              (try? normalized.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory) == true,
              (try? normalized.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
            throw Failure.invalidRoot
        }
        // A prior run or seeded preference file could reintroduce arbitrary
        // user paths. The launcher creates a fresh directory for every run.
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: normalized.path))
        if ReviewTrayRoute.isRequested(environment), environment[ReviewTrayRoute.resumeFlag] == "1" {
            // The tray route's second launch reopens the root its first launch
            // used. Only a root that launch claimed (its marker names this
            // root's id) may be reopened; whatever it saved is checked again
            // by `ReviewTrayRoute.preflightOrExit` before any store is built.
            let marker = normalized.appendingPathComponent(ReviewTrayRoute.ownerMarker)
            guard (try? marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  (try? marker.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  (try? String(contentsOf: marker, encoding: .utf8)) == id.uuidString else {
                throw Failure.invalidRoot
            }
        } else {
            var allowed: Set<String> = ["app.log", "idle-sample"]
            if ReviewTrayRoute.isRequested(environment) { allowed.formUnion(ReviewTrayRoute.freshNames) }
            guard names.isSubset(of: allowed) else { throw Failure.invalidRoot }
        }
        self.root = normalized.resolvingSymlinksInPath()
        self.id = id
    }

    enum Failure: Error { case invalidRoot }
    var preferencesDomain: String { root.appendingPathComponent("Preferences").path }
    var clipboardName: NSPasteboard.Name { .init("DroppyReview-\(id.uuidString)-clipboard") }
    var dragName: NSPasteboard.Name { .init("DroppyReview-\(id.uuidString)-drag") }
}

enum AppRuntime {
    static let review: IsolatedReviewConfiguration? = {
        guard let path = ProcessInfo.processInfo.environment["DROPPY_ISOLATED_REVIEW_ROOT"] else { return nil }
        do { return try IsolatedReviewConfiguration(root: URL(fileURLWithPath: path)) }
        catch {
            fputs("Invalid isolated review root; use scripts/review-isolated.sh.\n", stderr)
            exit(2)
        }
    }()
    static var isIsolated: Bool { review != nil }
    // UserDefaults is documented as thread-safe, and the review/standard
    // domain is fixed before any service reads this immutable reference.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard let review else { return .standard }
        return UserDefaults(suiteName: review.preferencesDomain)!
    }()
    static var home: URL { review?.root.appendingPathComponent("Home") ?? FileManager.default.homeDirectoryForCurrentUser }
    static var applicationSupport: URL {
        review?.root.appendingPathComponent("Application Support")
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var clipboard: NSPasteboard { review.map { NSPasteboard(name: $0.clipboardName) } ?? .general }
    static var dragBoard: NSPasteboard { NSPasteboard(name: review?.dragName ?? .drag) }

    @MainActor static func recordReviewReady(frames: [NSRect], startupMilliseconds: Double) {
        guard let review else { return }
        let report: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier,
            "preferencesDomain": review.preferencesDomain, "clipboard": clipboard.name.rawValue,
            "dragBoard": dragBoard.name.rawValue, "home": home.path,
            "frames": frames.map(NSStringFromRect), "startupMilliseconds": startupMilliseconds,
            "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
            "cfFixedUserHome": ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] ?? "",
            "standardDefaultsHome": NSHomeDirectory(), "appIsActive": NSApp.isActive,
            "scope": "Real app shell, offscreen panels; fake media/calendar/agent homes, isolated pasteboards/preferences; live HUD feeds and global input disabled."]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: review.root.appendingPathComponent("ready.json"), options: .atomic)
        }
    }

    @MainActor static func prepareReview() {
        guard let review else { return }
        defaults.register(defaults: ["didShowIntro": true, "soundEnabled": false,
            "settings.general.haptics": false, "settings.clipboard.icloudSync": false,
            "settings.droplet.lyrics": false, "settings.general.trackedFolders": false])
        CalendarService.shared.seedForPreview([])
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        _ = review // Startup completion is reported by AppDelegate after panels exist.
    }
}

public extension UserDefaults {
    /// Normal app preferences, or a temporary absolute domain in review mode.
    static var droppy: UserDefaults { AppRuntime.defaults }
}

public extension NSPasteboard {
    static var droppyClipboard: NSPasteboard { AppRuntime.clipboard }
}

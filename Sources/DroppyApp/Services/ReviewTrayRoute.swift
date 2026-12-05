import AppKit

/// Test-only route that seeds a disposable Basket tray in an isolated review
/// root and drives the production preview window, so file-tray recovery can
/// be checked across real process launches without the user's preferences,
/// files, focus or installed app.
///
/// Off unless `DROPPY_REVIEW_TRAY=1`, and then it fails closed: the process
/// exits before any Basket store is built unless it is an isolated review,
/// its bundle identifier is the review identifier bound to the review root,
/// CoreFoundation's home is redirected into that root, and every tray path
/// (seeded or saved by a previous launch) lives inside `<root>/Fixtures`.
/// `scripts/review-tray-move.sh` sets this up.
enum ReviewTrayRoute {
    static let flag = "DROPPY_REVIEW_TRAY"
    static let resumeFlag = "DROPPY_ISOLATED_REVIEW_RESUME"
    static let labelKey = "DROPPY_REVIEW_TRAY_LABEL"
    /// File name of the entry to preview; the first pinned entry without it.
    static let targetKey = "DROPPY_REVIEW_TRAY_TARGET"
    static let ownerMarker = "review-owner"
    static let seedName = "tray-seed.json"
    static let fixturesName = "Fixtures"
    static let cfHomeName = "CFHome"
    /// What the script may put in a fresh root besides the usual names.
    static let freshNames: Set<String> = [fixturesName, seedName, cfHomeName]

    enum Refusal: Error, Equatable {
        case notIsolated
        case productionIdentity
        case homeNotRedirected
        case badLabel
        case pathOutsideFixtures(String)
        case unreadableSeed
        case cannotClaimRoot
    }

    struct Plan: Equatable {
        let root: URL
        let label: String
        let resume: Bool
        var target: String? = nil
        var fixtures: URL { root.appendingPathComponent(ReviewTrayRoute.fixturesName, isDirectory: true) }
        var seed: URL { root.appendingPathComponent(ReviewTrayRoute.seedName) }
        var goFile: URL { root.appendingPathComponent("go-\(label)") }
    }

    static func isRequested(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[flag] == "1"
    }

    /// The review bundle identifier bound to one review root.
    static func reviewBundleID(for id: UUID) -> String {
        AppIdentity.bundleID + ".review." + id.uuidString.lowercased()
    }

    /// Nil when the route is not requested; a refusal when it is requested
    /// but isolation can't be guaranteed.
    static func plan(environment: [String: String], review: IsolatedReviewConfiguration?,
                     bundleID: String?) -> Result<Plan, Refusal>? {
        guard isRequested(environment) else { return nil }
        guard let review else { return .failure(.notIsolated) }
        guard bundleID == reviewBundleID(for: review.id) else { return .failure(.productionIdentity) }
        guard let home = environment["CFFIXED_USER_HOME"],
              URL(fileURLWithPath: home).resolvingSymlinksInPath().standardizedFileURL
                == review.root.appendingPathComponent(cfHomeName).resolvingSymlinksInPath().standardizedFileURL
        else { return .failure(.homeNotRedirected) }
        let label = environment[labelKey] ?? ""
        guard (1...32).contains(label.count),
              label.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") })
        else { return .failure(.badLabel) }
        let target = environment[targetKey]
        if let target, !isPlainName(target) { return .failure(.badLabel) }
        return .success(Plan(root: review.root, label: label, resume: environment[resumeFlag] == "1", target: target))
    }

    /// A bare file name: no separators, no dot-only names, at most 64.
    static func isPlainName(_ name: String) -> Bool {
        (1...64).contains(name.count) && !name.contains("/") && name != "." && name != ".."
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }

    /// Every path must resolve inside `fixtures`. Symlinks are resolved on
    /// the deepest part that exists, so a link inside the folder can't point
    /// out of it even when the file below it doesn't exist (yet).
    static func validate(paths: [String], fixtures: URL) -> Refusal? {
        guard let base = realPath(fixtures.path) else { return .pathOutsideFixtures(fixtures.path) }
        for path in paths {
            guard let real = realPath(path), real.hasPrefix(base + "/") else { return .pathOutsideFixtures(path) }
        }
        return nil
    }

    /// `realpath(3)` of the deepest existing ancestor plus the rest. Nil for
    /// an entry that exists but can't be resolved, such as a dangling link.
    static func realPath(_ path: String) -> String? {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        var rest: [String] = []
        while true {
            if let resolved = realpath(url.path, nil) {
                defer { free(resolved) }
                return ([String(cString: resolved)] + rest.reversed()).joined(separator: "/")
            }
            var info = stat()
            if lstat(url.path, &info) == 0 { return nil }
            guard url.path != "/" else { return nil }
            rest.append(url.lastPathComponent)
            url = url.deletingLastPathComponent()
        }
    }

    struct SeedEntry: Codable, Equatable {
        let path: String
        let pinned: Bool
    }

    // MARK: - Launch

    /// The checked plan for this process; set by `preflightOrExit`.
    @MainActor private(set) static var active: Plan?

    /// `.accessory` as always, except under the route: `.prohibited`, so
    /// neither AppKit's launch activation nor anything the preview does can
    /// make this process the active app.
    @MainActor static var activationPolicy: NSApplication.ActivationPolicy {
        active == nil ? .accessory : .prohibited
    }

    /// Every activation seen under the route, with where it came from.
    @MainActor private static var activations: [[String: Any]] = []
    @MainActor private static var activationObserver: NSObjectProtocol?

    /// Runs before any Basket store exists. Exits with status 3 on refusal.
    @MainActor static func preflightOrExit(defaults: UserDefaults = .droppy) {
        guard let result = plan(environment: ProcessInfo.processInfo.environment, review: AppRuntime.review,
                                bundleID: Bundle.main.bundleIdentifier) else { return }
        func refuse(_ refusal: Refusal) -> Never {
            fputs("Review tray route refused: \(refusal)\n", stderr)
            exit(3)
        }
        let plan: Plan
        switch result {
        case .failure(let refusal): refuse(refusal)
        case .success(let checked): plan = checked
        }
        // Whatever a previous launch saved must still be disposable.
        var saved: [String] = []
        for slot in 0..<BasketSlots.maximum {
            guard let data = defaults.data(forKey: BasketSlots.storeKey(forSlot: slot)) else { continue }
            guard let items = try? JSONDecoder().decode([ShelfTrayStore.Item].self, from: data) else {
                refuse(.unreadableSeed)
            }
            saved += items.flatMap { [$0.path] + ($0.source.map { [$0] } ?? []) }
        }
        if let refusal = validate(paths: saved, fixtures: plan.fixtures) { refuse(refusal) }
        // Watched from before NSApplication runs, so a launch-time
        // activation is caught too.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            let entry: [String: Any] = ["uptime": ProcessInfo.processInfo.systemUptime,
                                        "stack": Array(Thread.callStackSymbols.prefix(40))]
            onMain { activations.append(entry) }
        }
        // Claim the root so the second launch may reopen it.
        if !plan.resume, let id = AppRuntime.review?.id {
            do {
                try Data(id.uuidString.utf8).write(to: plan.root.appendingPathComponent(ownerMarker), options: .withoutOverwriting)
            } catch { refuse(.cannotClaimRoot) }
        }
        active = plan
    }

    /// Seeds slot 0 on a first launch, then waits for the script's go file,
    /// runs the tile's Quick Look chain on the target entry, records
    /// evidence in the root and quits.
    @MainActor static func run(store: ShelfTrayStore, defaults: UserDefaults = .droppy) {
        guard let plan = active else { return }
        if !plan.resume, store.items.isEmpty {
            guard let data = try? Data(contentsOf: plan.seed),
                  let entries = try? JSONDecoder().decode([SeedEntry].self, from: data) else {
                fputs("Review tray route refused: \(Refusal.unreadableSeed)\n", stderr)
                exit(3)
            }
            if let refusal = validate(paths: entries.map(\.path), fixtures: plan.fixtures) {
                fputs("Review tray route refused: \(refusal)\n", stderr)
                exit(3)
            }
            store.add(entries.map { URL(fileURLWithPath: $0.path) })
            for entry in entries where entry.pinned {
                if let id = store.items.first(where: { $0.path == entry.path })?.id { store.togglePin(id: id) }
            }
        }
        write(plan, name: "\(plan.label)-before.json", report(store: store))
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(120)
            while !FileManager.default.fileExists(atPath: plan.goFile.path) {
                guard Date() < deadline else { fputs("Review tray route: no go file\n", stderr); exit(4) }
                try? await Task.sleep(for: .milliseconds(200))
            }
            var after = report(store: store)
            after["activeBeforePreview"] = NSApp.isActive
            // A named target that's no longer in the tray previews nothing;
            // there is no fallback to another entry.
            let target: ShelfTrayStore.Item?
            if let name = plan.target { target = store.items.first { $0.name == name } }
            else { target = store.items.first(where: \.pinned) }
            after["target"] = target?.id.uuidString
            if let item = target {
                // The tile's Quick Look: perform(.quickLook) → verifiedOrExplain
                // → TrayShare.resolve → FilePreviewWindow.shared.show.
                switch TrayShare.resolve(item, in: store) {
                case .success(let url):
                    after["resolved"] = url.path
                    after["resolvedText"] = (try? String(contentsOf: url, encoding: .utf8)).map { String($0.prefix(80)) }
                    FilePreviewWindow.shared.show(url)
                    try? await Task.sleep(for: .seconds(2))
                    after["preview"] = FilePreviewWindow.shared.reviewState()
                    if let png = FilePreviewWindow.shared.reviewImage() {
                        try? png.write(to: plan.root.appendingPathComponent("\(plan.label)-preview.png"))
                    }
                case .failure(let reason):
                    after["blocked"] = "\(reason)"
                }
            }
            // Nil unless the production preview window was ever created.
            after["previewWindow"] = FilePreviewWindow.shared.reviewState()
            after["items"] = report(store: store)["items"]
            after["appIsActive"] = NSApp.isActive
            after["activationPolicy"] = NSApp.activationPolicy().rawValue
            after["activations"] = activations
            after["frontmostApp"] = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            write(plan, name: "\(plan.label)-after.json", after)
            defaults.synchronize()
            NSApp.terminate(nil)
        }
    }

    @MainActor private static func report(store: ShelfTrayStore) -> [String: Any] {
        ["bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
         "pid": ProcessInfo.processInfo.processIdentifier,
         "items": store.items.map { item -> [String: Any] in
            ["id": item.id.uuidString, "path": item.path, "pinned": item.pinned, "missing": item.isMissing()]
         }]
    }

    private static func write(_ plan: Plan, name: String, _ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: plan.root.appendingPathComponent(name), options: .atomic)
    }
}

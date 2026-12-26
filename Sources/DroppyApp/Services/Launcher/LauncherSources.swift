import AppKit
import CoreServices
import Darwin
import Foundation

enum LauncherSources {
    /// Apps are discovered once and mapped to candidates purely, so ranking can
    /// be tested against records without launching anything.
    static func appCandidates(_ records: [LauncherAppRecord]) -> [LauncherCandidate] {
        records.map { app in
            LauncherCandidate(
                id: "app.\(app.path)",
                title: app.name,
                subtitle: app.bundleID,
                keywords: "app application launch open \(app.bundleID ?? "")",
                symbol: "app.dashed",
                group: .apps,
                kind: .app,
                payload: .app(path: app.path)
            )
        }
    }

    /// One launcher row for a running regular app, or nil when there is
    /// nothing a person could launch. A process can register as a regular app
    /// with a bundle that is not an `.app` (the test host's `.xctest` is the
    /// everyday example), and a row for it would open nothing.
    static func runningAppRecord(name: String?, bundlePath: String, bundleID: String?) -> LauncherAppRecord? {
        let url = URL(fileURLWithPath: bundlePath)
        guard url.pathExtension == "app" else { return nil }
        let resolved = name?.isEmpty == false ? name! : url.deletingPathExtension().lastPathComponent
        guard !resolved.isEmpty else { return nil }
        return LauncherAppRecord(name: resolved, path: url.path, bundleID: bundleID)
    }

    static func discoverApps() -> [LauncherAppRecord] {
        var result: [LauncherAppRecord] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let url = app.bundleURL,
                  let record = runningAppRecord(name: app.localizedName, bundlePath: url.path,
                                                bundleID: app.bundleIdentifier) else { continue }
            result.append(record)
        }
        let fileManager = FileManager.default
        let folders = ["/Applications", NSHomeDirectory() + "/Applications"]
        for folder in folders {
            guard let urls = try? fileManager.contentsOfDirectory(
                at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil
            ) else { continue }
            for url in urls where url.pathExtension == "app" {
                let bundle = Bundle(url: url)
                let name = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                    ?? url.deletingPathExtension().lastPathComponent
                result.append(LauncherAppRecord(name: name, path: url.path, bundleID: bundle?.bundleIdentifier))
            }
        }
        var seen = Set<String>()
        return result.filter { seen.insert($0.path).inserted }
    }

    /// Settings rows come from the routes that already exist; no new pane is
    /// invented and no row is drawn without an action behind it.
    static func settingsCandidates(routes: [SettingsRoute]) -> [LauncherCandidate] {
        routes.map { route in
            LauncherCandidate(
                id: "settings.\(route.rawValue)",
                title: L10n.s(route.title),
                subtitle: L10n.s("Settings"),
                keywords: "settings preferences \(route.keywords)",
                symbol: route.symbol,
                group: .settings,
                kind: .settingsPane,
                payload: .settingsPane(route: route.rawValue)
            )
        }
    }

    static func clipCandidates(_ clips: [ClipboardRecord]) -> [LauncherCandidate] {
        clips.map { clip in
            LauncherCandidate(
                id: "clip.\(clip.id)",
                title: clip.title,
                subtitle: clip.subtitle,
                keywords: "clipboard copy paste clip",
                symbol: "clipboard",
                group: .clips,
                kind: .clip,
                payload: .clip(id: clip.id)
            )
        }
    }

    static func snippetCandidates(_ snippets: [LauncherSnippet]) -> [LauncherCandidate] {
        snippets.map { snippet in
            LauncherCandidate(
                id: "snippet.\(snippet.id)",
                title: snippet.title,
                subtitle: snippet.text,
                keywords: "snippet saved text fragment",
                symbol: "text.alignleft",
                group: .snippets,
                kind: .snippet,
                payload: .snippet(id: snippet.id)
            )
        }
    }

    static func windowCandidates(_ entries: [WindowEntry]) -> [LauncherCandidate] {
        entries.map { entry in
            LauncherCandidate(
                id: "window.\(entry.number)",
                title: entry.title,
                subtitle: entry.owner,
                keywords: "window open switch \(entry.owner)",
                symbol: "rectangle.on.rectangle",
                group: .windows,
                kind: .window,
                payload: .window(owner: entry.owner)
            )
        }
    }

    static func fileCandidates(_ hits: [LauncherFileHit]) -> [LauncherCandidate] {
        hits.map { hit in
            LauncherCandidate(
                id: "file.\(hit.path)",
                title: hit.name,
                subtitle: hit.path,
                keywords: "file document \(hit.path)",
                symbol: "doc",
                group: .files,
                kind: .file,
                payload: .file(path: hit.path)
            )
        }
    }

    /// Groups ranked rows without changing their relative order. Each source
    /// gets a fair slice before the overall cap, so one noisy source (a big
    /// Applications folder) can't crowd out settings or clips.
    static func grouped(_ items: [LauncherItem], limit: Int = LauncherLimits.maxResults) -> [LauncherSection] {
        var remaining = max(0, limit)
        return LauncherGroup.displayOrder.compactMap { group in
            guard remaining > 0 else { return nil }
            let rows = Array(items.filter { $0.group == group }.prefix(min(LauncherLimits.maxResultsPerGroup, remaining)))
            guard !rows.isEmpty else { return nil }
            remaining -= rows.count
            return LauncherSection(group: group, items: rows)
        }
    }
}

/// Plain clip data for the pure provider. The live store is read at search
/// time and converted into these records on the main actor.
struct ClipboardRecord: Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
}

extension LauncherSources {
    /// Adapts real `ClipboardItem`s into plain records — capped, since a long
    /// history must not crowd the other groups. `typeLabel` is a fixed
    /// English tag on the item; it becomes display text here, so it is
    /// localized at this seam.
    static func clipRecords(_ items: [ClipboardItem], limit: Int = 60) -> [ClipboardRecord] {
        items.prefix(limit).map {
            ClipboardRecord(
                id: $0.id.uuidString,
                title: $0.previewText,
                subtitle: "\(L10n.s($0.typeLabel)) · \($0.timeFormatted)"
            )
        }
    }
}

// MARK: - Spotlight-style file search

/// `NSMetadataQuery` needs a run loop, so the query itself stays on main and
/// every result is published through `onMain`. A fixed timeout stops a slow
/// index from ever holding the panel open, and a token keeps a late timer from
/// answering a newer query.
@MainActor
final class LauncherFileSearch {
    private var query: NSMetadataQuery?
    private var pending: (([LauncherFileHit]) -> Void)?
    private var token = UUID()
    /// Block observers are removed by their tokens; `removeObserver(self, …)`
    /// does nothing for them, so they used to pile up with every search.
    private var observers: [NSObjectProtocol] = []

    /// `scopes` narrows the index AND adds a direct filesystem walk:
    /// Spotlight never indexes temp or hidden folders, so a scoped query
    /// would otherwise answer empty while real files sit there. Nil scopes
    /// means the whole index, as before.
    func search(_ text: String, scopes: [URL]? = nil) async -> [LauncherFileHit] {
        let folders = (scopes ?? []).filter { $0.isFileURL }
        guard !folders.isEmpty else { return await indexSearch(text) }
        async let indexed = indexSearch(text, scopes: folders)
        let walked = await StructuredOffMain.immediate(priority: .userInitiated) {
            Self.scanHits(in: folders, matching: text)
        }
        let indexHits = await indexed
        return Self.mergedHits([indexHits, walked])
    }

    /// The two sources can spell one file differently: Spotlight's
    /// `kMDItemPath` and a filesystem walk under `/var` disagree about
    /// `/private/var`, and a scope itself may be a symlink. Canonicalising
    /// before dedup is what makes "one file, one row" hold for either source.
    nonisolated static func canonicalPath(_ path: String) -> String {
        // Foundation's resolvingSymlinksInPath() leaves /var as /var on this
        // OS even when /var is a symlink to /private/var — measured here.
        // realpath() resolves the whole chain for a real hit; only a vanished
        // file falls back to a merely standardised spelling.
        guard let resolved = realpath(path, nil) else {
            return URL(fileURLWithPath: path).standardizedFileURL.path
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Pure merge of the index and walk results. Groups are kept in priority
    /// order (index first) and the overall cap is applied after dedup.
    nonisolated static func mergedHits(
        _ groups: [[LauncherFileHit]], limit: Int = LauncherLimits.fileResults
    ) -> [LauncherFileHit] {
        var seen: Set<String> = []
        var result: [LauncherFileHit] = []
        for hits in groups {
            for hit in hits {
                let path = canonicalPath(hit.path)
                guard seen.insert(path).inserted else { continue }
                result.append(LauncherFileHit(name: hit.name, path: path))
                guard result.count < limit else { return result }
            }
        }
        return result
    }

    /// Depth-bounded walk behind the scoped search, using the same folded
    /// name match the index applies, so results agree whether a folder is
    /// indexed or not. The visit cap keeps a huge tree honest.
    nonisolated static func scanHits(
        in scopes: [URL], matching term: String, fileManager: FileManager = .default
    ) -> [LauncherFileHit] {
        let needle = LauncherRanking.normalize(term)
        guard !needle.isEmpty else { return [] }
        var hits: [LauncherFileHit] = []
        var visited = 0
        for scope in scopes {
            guard let enumerator = fileManager.enumerator(
                at: scope,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                visited += 1
                guard visited <= 2_000 else { return hits }
                if enumerator.level > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                let name = url.lastPathComponent
                guard LauncherRanking.normalize(name).contains(needle) else { continue }
                // Both sources go through the same canonical spelling before
                // the merge, so an alias and its target are one row.
                hits.append(LauncherFileHit(name: name, path: Self.canonicalPath(url.path)))
                guard hits.count < LauncherLimits.fileResults else { return hits }
            }
        }
        return hits
    }

    private func indexSearch(_ text: String, scopes: [URL]? = nil) async -> [LauncherFileHit] {
        await withCheckedContinuation { continuation in
            start(text, scopes: scopes) { hits in continuation.resume(returning: hits) }
        }
    }

    isolated deinit { finish([]) }

    func cancel() { finish([]) }

    private func start(_ text: String, scopes: [URL]?, completion: @escaping ([LauncherFileHit]) -> Void) {
        finish([])
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { completion([]); return }
        pending = completion
        let token = UUID()
        self.token = token

        let predicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", term)
        let query = NSMetadataQuery()
        query.predicate = predicate
        if let scopes { query.searchScopes = scopes }
        query.sortDescriptors = [NSSortDescriptor(key: kMDItemFSName as String, ascending: true)]
        self.query = query

        observers = [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate].map { name in
            NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                onMain { self?.collect(token: token) }
            }
        }
        query.start()

        // A timeout is a result too: an unfinished index yields whatever it
        // has gathered, never an invented hit.
        let limit = LauncherLimits.fileSearchTimeout
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
            onMain { self?.collect(token: token) }
        }
    }

    private func collect(token: UUID) {
        guard token == self.token, let query, let pending else { return }
        query.disableUpdates()
        var hits: [LauncherFileHit] = []
        for index in 0..<min(query.resultCount, LauncherLimits.fileResults) {
            guard let item = query.result(at: index) as? NSMetadataItem else { continue }
            guard let path = item.value(forAttribute: kMDItemPath as String) as? String else { continue }
            let canonical = Self.canonicalPath(path)
            hits.append(LauncherFileHit(name: (canonical as NSString).lastPathComponent, path: canonical))
        }
        self.pending = nil
        self.query = nil
        query.stop()
        removeObservers()
        onMain { pending(hits) }
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func finish(_ hits: [LauncherFileHit]) {
        query?.stop()
        removeObservers()
        query = nil
        let callback = pending
        pending = nil
        if let callback { onMain { callback(hits) } }
    }
}

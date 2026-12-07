import AppKit
import CoreServices
import Darwin
import Foundation

// MARK: - Pure ranking

/// Deterministic, side-effect-free scoring. Nothing here touches the desktop,
/// so it can be measured and asserted in a test with a fixed fixture list.
enum LauncherRanking {
    /// Case- and diacritic-insensitive comparison key.
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A query folded once per search, not once per candidate. Folding is the
    /// expensive part of scoring and a launcher must stay inside its budget.
    struct NormalizedQuery {
        let text: String
        let words: [String]
        init(_ raw: String) {
            text = LauncherRanking.normalize(raw)
            words = text.split(separator: " ").map(String.init)
        }
    }

    /// Higher is better; 0 means "not a match". Prefixes and word starts beat
    /// loose substrings, which beat initials and subsequence guesses.
    static func score(query: String, title: String, subtitle: String?, keywords: String?) -> Int {
        score(query: NormalizedQuery(query),
              normalizedTitle: normalize(title),
              normalizedSubtitle: normalize(subtitle ?? ""),
              normalizedKeywords: normalize(keywords ?? ""))
    }

    /// Hot path: the candidate's folded fields were computed at construction.
    static func score(query: NormalizedQuery, candidate: LauncherCandidate) -> Int {
        score(query: query,
              normalizedTitle: candidate.normalizedTitle,
              normalizedSubtitle: candidate.normalizedSubtitle,
              normalizedKeywords: candidate.normalizedKeywords)
    }

    private static func score(query: NormalizedQuery, normalizedTitle t: String,
                              normalizedSubtitle s: String, normalizedKeywords k: String) -> Int {
        let q = query.text
        guard !q.isEmpty else { return 0 }

        if t == q { return 130 }
        if t.hasPrefix(q) { return 110 - min(max(t.count - q.count, 0), 20) }
        if hasWordPrefix(q, in: t) { return 92 }
        if hasWordPrefix(q, in: s) { return 74 }
        if t.contains(q) { return 60 }
        if hasWordPrefix(q, in: k) { return 44 }
        if k.contains(q) { return 34 }
        if s.contains(q) { return 24 }
        // A multi-word query should still find results that match any of its
        // words ("app set" → App tiles and the Settings group), ranking those
        // matching every word above the partial ones.
        let words = query.words
        if words.count > 1 {
            let matched = words.filter { word in
                t.contains(word) || s.contains(word) || k.contains(word)
            }.count
            if matched > 0 { return 12 + matched * 6 }
        }
        if q.count > 1, hasInitialsPrefix(q, in: t) { return 16 }
        if isSubsequence(q, in: t), q.count > 1 { return 8 }
        return 0
    }

    /// Scores, filters, orders and caps candidates in one pure step.
    static func ranked(
        _ candidates: [LauncherCandidate],
        query: String,
        cap: Int = LauncherLimits.maxResults
    ) -> [LauncherItem] {
        let folded = NormalizedQuery(query)
        let scored: [LauncherItem] = candidates.compactMap { candidate in
            let value = score(query: folded, candidate: candidate)
            return value > 0 ? LauncherItem(candidate, score: value) : nil
        }
        let ordered = scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.sortKey != $1.sortKey { return $0.sortKey < $1.sortKey }
            return $0.id < $1.id
        }
        return Array(ordered.prefix(max(0, min(cap, LauncherLimits.rankingPool))))
    }

    private static func hasWordPrefix(_ prefix: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: prefix, range: searchStart..<text.endIndex) {
            if range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] == " " {
                return true
            }
            searchStart = text.index(after: range.lowerBound)
        }
        return false
    }

    private static func hasInitialsPrefix(_ prefix: String, in text: String) -> Bool {
        var needleIndex = prefix.startIndex
        var atWordStart = true
        for ch in text {
            if ch == " " {
                atWordStart = true
            } else if atWordStart {
                atWordStart = false
                if ch != prefix[needleIndex] { return false }
                needleIndex = prefix.index(after: needleIndex)
                if needleIndex == prefix.endIndex { return true }
            }
        }
        return needleIndex == prefix.endIndex
    }

    private static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        var index = haystack.startIndex
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else { return false }
            index = haystack.index(after: found)
        }
        return true
    }
}

// MARK: - Providers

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

    static func discoverApps() -> [LauncherAppRecord] {
        var result: [LauncherAppRecord] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let url = app.bundleURL else { continue }
            result.append(LauncherAppRecord(
                name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                path: url.path,
                bundleID: app.bundleIdentifier
            ))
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
        let walked = await Task.detached(priority: .userInitiated) {
            Self.scanHits(in: folders, matching: text)
        }.value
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

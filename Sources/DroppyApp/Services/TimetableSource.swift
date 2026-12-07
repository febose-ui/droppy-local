import Foundation
import os

/// Reads the school timetable that StudyEnhanced keeps in its local WebKit
/// storage. Read-only: Droppy never writes to another app's data.
actor TimetableSource {
    static let shared = TimetableSource()

    private(set) var events: [CalendarEntry] = []
    private(set) var available = false
    private var lastAttempt: Date?
    private var lastAttemptSucceeded = false
    private var lastSignature: String?

    private let storagePaths: [String]?
    /// The Canvas sync's own cache (`CanvasFeedCache`). Nil reads none.
    private let canvasCachePath: String?
    private let reloadGap: TimeInterval
    /// How many times sqlite3 has been asked for the timetable. Tests use it to
    /// show an untouched store is not reread.
    private(set) var readCount = 0
    /// Bumped by every successful read. A caller with its own throttle compares
    /// it with the value it last published, so a fresh read is never held back
    /// by that throttle.
    private(set) var generation = 0
    private static let dateTimeFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    private static func parseLocalDateTime(_ stamp: String) -> Date? {
        dateTimeFormatterLock.withLock { formatter in
            if formatter.timeZone != .current { formatter.timeZone = .current }
            return formatter.date(from: stamp)
        }
    }

    /// Injected `storagePaths` (tests) read no Canvas cache unless one is given,
    /// so a test never picks up the owner's real homework.
    init(storagePaths: [String]? = nil, canvasCachePath: String? = nil, changedReloadGap: TimeInterval = TimetableSource.changedReloadGap) {
        self.storagePaths = storagePaths
        self.canvasCachePath = canvasCachePath ?? (storagePaths == nil ? CanvasFeedCache.defaultPath : nil)
        self.reloadGap = changedReloadGap
    }

    private let key = "cadence_curated_schedule_v11"
    private let includedCategories: Set<String> = [
        "sch-tutor-time", "sch-computer-science", "sch-geography",
        "sch-global-perspectives", "sch-maths", "sch-year-group",
        "sch-rise", "sch-break", "sch-lunch", "sch-free",
        "exams", "canvas-homework", "tutor",
    ]

    private let colours: [String: String] = [
        "sch-tutor-time": "#3B5BDB",
        "sch-computer-science": "#0A84FF",
        "sch-geography": "#32D74B",
        "sch-global-perspectives": "#FF9F0A",
        "sch-maths": "#8B5CF6",
        "sch-year-group": "#64D2FF",
        "sch-rise": "#FF453A",
        "sch-break": "#5E5CE6",
        "sch-lunch": "#FF2D92",
        "sch-free": "#D4B106",
        "exams": "#FF453A",
        "canvas-homework": "#FF9F0A",
        "tutor": "#AF52DE",
    ]

    /// A changed store is reread after this short gap, however large `maxAge`
    /// is, so homework StudyEnhanced just wrote shows within seconds. WebKit
    /// can write several times in a burst; the gap keeps that to one read.
    static let changedReloadGap: TimeInterval = 2
    /// An untouched store is trusted for at least this long: statting the
    /// files is free, spawning sqlite3 is not. The long re-read is only a
    /// safety net for a change the file stamps cannot show.
    static let unchangedRecheck: TimeInterval = 120

    /// Size and modification time (to the nanosecond) of each database and its
    /// write-ahead log. WebKit writes a localStorage change to the `-wal` file
    /// first and only folds it into the main file later, so both are watched.
    /// Statting is microseconds; the sqlite3 read it can skip is not.
    private func storageSignature() -> String {
        var parts: [String] = []
        for path in databasePaths() where !path.isEmpty {
            for suffix in ["", "-wal"] {
                let file = path + suffix
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: file) else {
                    parts.append("\(file):-")
                    continue
                }
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? -1
                let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                parts.append("\(file):\(size):\(stamp)")
            }
        }
        if let canvasCachePath {
            parts.append(CanvasFeedCache.stamp(atPath: canvasCachePath))
        }
        return parts.joined(separator: "|")
    }


    func reloadIfNeeded(maxAge: TimeInterval = 20) {
        // Taken before the read: a write that lands while sqlite3 runs leaves
        // the stored signature behind, so the next call sees it and rereads.
        let signature = storageSignature()
        if let lastAttempt {
            let age = Date().timeIntervalSince(lastAttempt)
            if lastAttemptSucceeded {
                let moved = signature != lastSignature
                let window = moved ? min(maxAge, reloadGap) : max(maxAge, Self.unchangedRecheck)
                if age < window { return }
            } else if age < min(maxAge, reloadGap) {
                return
            }
        }
        readCount += 1
        let (data, ok) = readValue()
        lastAttempt = Date()
        lastAttemptSucceeded = ok
        // A failed read (WebKit holding the database lock) must not wipe a
        // good timetable, nor cache emptiness: keep the last good reading and
        // retry on the next call. Only a successful read records the
        // signature the next call compares against.
        guard ok else { return }
        lastSignature = signature
        generation += 1

        let stored = data
            .flatMap(StudyEnhancedStorage.text(from:))
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] }
        // StudyEnhanced only copies Canvas into its store while its window is
        // open; the sync process writes every fetch to its cache at once. With
        // a usable cache, Canvas entries come from there, by the same rule
        // StudyEnhanced applies on load: every `canvas:` entry is replaced.
        let feed = canvasCachePath.flatMap(CanvasFeedCache.events(atPath:))
        guard let parsed = CanvasFeedCache.merge(stored: stored, feed: feed) else {
            available = false
            events = []
            return
        }

        var loaded: [CalendarEntry] = []
        loaded.reserveCapacity(parsed.count)
        // Two identical id-less slots would derive the same id; number repeats
        // in store order so each stays unique and stable across reads.
        var derivedCounts: [String: Int] = [:]
        var dateCache: [String: Date] = [:]
        func localDate(_ date: String, _ time: String) -> Date? {
            let key = "\(date) \(time)"
            if let hit = dateCache[key] { return hit }
            guard let parsedDate = Self.parseLocalDateTime(key) else { return nil }
            dateCache[key] = parsedDate
            return parsedDate
        }
        for item in parsed {
            guard let date = item["date"] as? String,
                  let startTime = item["startTime"] as? String,
                  let category = item["category"] as? String,
                  includedCategories.contains(category) else { continue }
            guard let start = localDate(date, startTime) else { continue }

            let endTime = item["endTime"] as? String ?? startTime
            let end = localDate(date, endTime) ?? start.addingTimeInterval(3600)
            let title = (item["title"] as? String ?? "Untitled").trimmingCharacters(in: .whitespacesAndNewlines)
            let location = (item["location"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            loaded.append(CalendarEntry(
                id: Self.unique(Self.stableID(item, date: date, startTime: startTime, category: category), counts: &derivedCounts),
                title: clean(title),
                start: start,
                end: end,
                isAllDay: false,
                calendarName: "School",
                colorHex: colours[category] ?? "#0A84FF",
                location: (location?.isEmpty ?? true) ? nil : location,
                category: category,
                link: (item["link"] as? String).flatMap(URL.init(string:)),
                notes: Self.cleanNotes(item["notes"] as? String)
            ))
        }

        events = loaded.sorted { $0.start < $1.start }
        available = true
    }

    func events(from start: Date, to end: Date) -> [CalendarEntry] {
        reloadIfNeeded()
        return events.filter { ($0.end > start || $0.start >= start) && $0.start < end }
    }

    /// Homework due in the next `days` days — and overdue by up to `daysBack`.
    /// The Homework page and the Schedule pill are built to show overdue work
    /// (the red "N overdue" treatment and the Tonight bucket); a deadline that
    /// slipped past yesterday must not silently drop out of the feed or the
    /// student never sees it again. Thirty days back keeps a missed deadline
    /// nagging without dragging a whole term of unticked history along.
    func upcomingHomework(days: Int = 10, daysBack: Int = 30) -> [CalendarEntry] {
        reloadIfNeeded()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let end = calendar.date(byAdding: .day, value: days, to: today),
              let since = calendar.date(byAdding: .day, value: -daysBack, to: today) else { return [] }
        return events
            .filter {
                $0.category == "canvas-homework"
                    && !Self.isSupportSession($0.title)
                    && $0.start >= since
                    && $0.start < end
            }
            .sorted { $0.start < $1.start }
    }

    private static func unique(_ id: String, counts: inout [String: Int]) -> String {
        let seen = counts[id, default: 0]
        counts[id] = seen + 1
        return seen == 0 ? id : "\(id)#\(seen + 1)"
    }

    /// An entry without an id from StudyEnhanced must still have the same
    /// identity on every read: `completedHomework` is keyed by that id, so a
    /// fresh UUID each time (the load repeats every 20s) would silently lose
    /// every tick-off. Prefer the store's id when it has one; otherwise derive
    /// one from the fields that identify the timetable slot.
    private static func stableID(_ item: [String: Any], date: String, startTime: String, category: String) -> String {
        if let id = item["id"] as? String, !id.isEmpty { return id }
        let title = (item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let endTime = item["endTime"] as? String ?? ""
        return "sch-\(date)-\(startTime)-\(endTime)-\(category)-\(title)"
    }

    /// Canvas files timetabled support lessons ("Mathematics support lesson",
    /// "A-Level support session") under homework. They are lessons, not
    /// assignments, so the island never lists them as work.
    nonisolated static func isSupportSession(_ title: String) -> Bool {
        let lowered = title.lowercased()
        return lowered.contains("support lesson") || lowered.contains("support session")
    }

    /// Canvas descriptions arrive with blank lines between every bullet;
    /// fold them so a short brief reads as one block under the row.
    nonisolated static func cleanNotes(_ notes: String?) -> String? {
        guard let notes else { return nil }
        let lines = notes
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private func clean(_ title: String) -> String {
        let scalars = title.unicodeScalars.drop { !CharacterSet.alphanumerics.contains($0) && !$0.isASCII }
        let trimmed = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? title : trimmed
    }

    // MARK: Storage

    /// The value and whether the store could be read. A missing file is a
    /// real absence (StudyEnhanced not installed); an existing file that
    /// fails to read is a transient failure and must not be cached as empty.
    private func readValue() -> (data: Data?, ok: Bool) {
        var ok = true
        for path in databasePaths() where !path.isEmpty {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let (data, success) = query(path: path)
            if let data { return (data, true) }
            if !success { ok = false }
        }
        return (nil, ok)
    }

    private func databasePaths() -> [String] {
        if let storagePaths { return storagePaths }
        return StudyEnhancedStorage.databasePaths()
    }

    private func query(path: String) -> (Data?, Bool) {
        // WebKit owns the live database; ask the system sqlite3 CLI for the value
        // as hex so NUL bytes in the stored JSON survive the pipe.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            "-readonly",
            "-cmd", ".timeout 1000",
            path,
            "SELECT hex(value) FROM ItemTable WHERE key = '\(key)' LIMIT 1;",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (nil, false)
        }
        // Drain the pipe before waiting: the hex blob is larger than the pipe
        // buffer. And never wait on a stuck reader: .timeout covers a busy
        // lock, but a wedged sqlite3 would hang this actor (and every
        // CalendarService load queued behind it) forever.
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: stop)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationStatus == 0 else { return (nil, false) }

        guard let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty else { return (nil, true) }
        return (Data(hexString: text), true)
    }
}

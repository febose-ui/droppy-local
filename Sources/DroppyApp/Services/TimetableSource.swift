import Foundation

/// Reads the school timetable that StudyEnhanced keeps in its local WebKit
/// storage. Read-only: Droppy never writes to another app's data.
actor TimetableSource {
    static let shared = TimetableSource()

    private(set) var events: [CalendarEntry] = []
    private(set) var available = false
    private var lastLoaded: Date?

    private let storagePaths: [String]?

    init(storagePaths: [String]? = nil) { self.storagePaths = storagePaths }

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

    func reloadIfNeeded(maxAge: TimeInterval = 20) {
        if let lastLoaded, Date().timeIntervalSince(lastLoaded) < maxAge { return }
        let (data, ok) = readValue()
        // A failed read (WebKit holding the database lock) must not wipe a
        // good timetable for the whole window, nor cache emptiness: keep the
        // last good reading and retry on the next call. Only a successful
        // read starts the cache clock.
        guard ok else { return }
        lastLoaded = Date()

        guard let data else {
            available = false
            events = []
            return
        }

        guard let text = StudyEnhancedStorage.text(from: data),
              let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else {
            available = false
            events = []
            return
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var loaded: [CalendarEntry] = []
        // Two identical id-less slots would derive the same id; number repeats
        // in store order so each stays unique and stable across reads.
        var derivedCounts: [String: Int] = [:]
        for item in parsed {
            guard let date = item["date"] as? String,
                  let startTime = item["startTime"] as? String,
                  let category = item["category"] as? String,
                  includedCategories.contains(category) else { continue }
            guard let start = formatter.date(from: "\(date) \(startTime)") else { continue }

            let endTime = item["endTime"] as? String ?? startTime
            let end = formatter.date(from: "\(date) \(endTime)") ?? start.addingTimeInterval(3600)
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
                link: (item["link"] as? String).flatMap(URL.init(string:))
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

import Foundation

/// A topic deck StudyEnhanced keeps for a syllabus unit, and how much of it
/// has been ticked off there. Droppy only reads this; revision itself happens
/// in StudyEnhanced.
struct RevisionTopic: Identifiable, Equatable, Sendable {
    /// StudyEnhanced's unit key, e.g. "A Level|9618|01-information-representation".
    let id: String
    let stage: String
    let subjectCode: String
    let title: String
    let cardsDone: Int
}

/// A timetable subject mapped to the syllabus StudyEnhanced files decks under.
struct RevisionSubject: Equatable, Sendable {
    let code: String
    let name: String

    static let maths = RevisionSubject(code: "9709", name: "Maths")
    static let computerScience = RevisionSubject(code: "9618", name: "Computer Science")
    static let geography = RevisionSubject(code: "9696", name: "Geography")
    static let globalPerspectives = RevisionSubject(code: "9239", name: "Global Perspectives")

    /// Recognises the subject named in a timetable entry or Canvas title. An
    /// explicit syllabus code ("0478 Computer Science: Paper 2") wins over the
    /// keyword, so an IGCSE exam never pulls up the A Level decks.
    static func matching(_ text: String) -> RevisionSubject? {
        if let code = code(namedIn: text), let name = name(for: code) {
            return RevisionSubject(code: code, name: name)
        }
        let lowered = text.lowercased()
        if lowered.contains("math") { return .maths }
        if lowered.contains("computer") { return .computerScience }
        if lowered.contains("geograph") { return .geography }
        if lowered.contains("global") || lowered.contains("perspectives") { return .globalPerspectives }
        return nil
    }

    /// A four-digit syllabus code in the text, but never a year.
    static func code(namedIn text: String) -> String? {
        text.split { !$0.isNumber }
            .first { $0.count == 4 && !(1900...2100).contains(Int($0) ?? 0) }
            .map(String.init)
    }

    private static func name(for code: String) -> String? {
        switch code {
        case "9709": "Maths"
        case "9618", "0478": "Computer Science"
        case "9696", "0460": "Geography"
        case "9239", "8021": "Global Perspectives"
        default: nil
        }
    }

    /// "A Level" when the entry names a stage, so decks for the right syllabus win.
    static func stage(namedIn text: String) -> String? {
        let lowered = text.lowercased()
        if lowered.contains("a level") || lowered.contains("a-level") { return "A Level" }
        if lowered.contains("igcse") { return "IGCSE" }
        return nil
    }
}

/// Reads StudyEnhanced's deck keys: which topics exist and how many cards in
/// each have been marked done.
actor RevisionSource {
    static let shared = RevisionSource()

    struct Snapshot: Equatable, Sendable {
        var topics: [RevisionTopic] = []
        /// The unit last opened in StudyEnhanced, if any.
        var lastStudied: String?
    }

    private let storagePaths: [String]?
    private var current = Snapshot()
    private var lastLoaded: Date?

    init(storagePaths: [String]? = nil) { self.storagePaths = storagePaths }

    func load(maxAge: TimeInterval = 60) -> Snapshot {
        if let lastLoaded, Date().timeIntervalSince(lastLoaded) < maxAge { return current }
        let (snapshot, ok) = read()
        // A failed read (a locked or damaged store) must not cache emptiness
        // for the whole window: keep the last good snapshot and retry on the
        // next call. Only a successful read starts the cache clock.
        if ok {
            current = snapshot
            lastLoaded = Date()
        }
        return current
    }

    private func read() -> (Snapshot, Bool) {
        let paths = storagePaths ?? StudyEnhancedStorage.databasePaths()
        let (values, ok) = StudyEnhancedStorage.readValues(matching: "se.notes.%", paths: paths)
        var doneByUnit: [String: Int] = [:]
        var units = Set<String>()
        for (key, value) in values {
            if key.hasPrefix(Self.donePrefix) {
                let unit = String(key.dropFirst(Self.donePrefix.count))
                units.insert(unit)
                doneByUnit[unit] = Self.doneCount(in: value)
            } else if key.hasPrefix(Self.cardPrefix) || key.hasPrefix(Self.deckPrefix) {
                // Opening a deck records its position even before any card is
                // ticked, so the topic still exists with no progress.
                let prefix = key.hasPrefix(Self.cardPrefix) ? Self.cardPrefix : Self.deckPrefix
                units.insert(String(key.dropFirst(prefix.count)))
            }
        }

        var topics: [RevisionTopic] = []
        for unit in units {
            let parts = unit.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let code = String(parts[1])
            topics.append(RevisionTopic(
                id: unit,
                stage: String(parts[0]),
                subjectCode: code,
                title: Self.title(for: String(parts[2]), code: code),
                cardsDone: doneByUnit[unit] ?? 0
            ))
        }
        return (Snapshot(
            topics: topics.sorted { lhs, rhs in
                lhs.cardsDone != rhs.cardsDone ? lhs.cardsDone > rhs.cardsDone : lhs.title < rhs.title
            },
            lastStudied: values["se.notes.last"]
        ), ok)
    }

    private static let donePrefix = "se.notes.cardDone."
    private static let cardPrefix = "se.notes.card."
    private static let deckPrefix = "se.notes.deck."

    private static func doneCount(in value: String) -> Int {
        guard let data = value.data(using: .utf8),
              let done = try? JSONSerialization.jsonObject(with: data) as? [String: Bool] else { return 0 }
        return done.values.filter { $0 }.count
    }

    /// "caie-9618-1-information-representation" and "P1-01-quadratics" carry a
    /// source marker, the syllabus code and section numbers before the words.
    static func title(for unit: String, code: String) -> String {
        var parts = unit.split(separator: "-").map(String.init)
        while let first = parts.first, !first.isEmpty {
            let lowered = first.lowercased()
            let marker = lowered == "caie" || lowered == "official" || lowered == code.lowercased()
            let sectionNumber = first.allSatisfy { $0.isNumber }
            let shortCode = parts.count > 1 && first.count <= 3 && first.contains { $0.isLetter } && lowered != "sql"
            guard marker || sectionNumber || shortCode else { break }
            parts.removeFirst()
        }
        let words = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard let first = words.first else { return unit }
        return first.uppercased() + words.dropFirst()
    }
}

/// Keeps the deck snapshot in memory for the island, refreshing rarely: the read
/// spawns sqlite3, so it must never happen on every redraw.
@MainActor
final class RevisionService: ObservableObject {
    static let shared = RevisionService()

    @Published private(set) var topics: [RevisionTopic] = []
    @Published private(set) var lastStudied: String?

    private let source: RevisionSource
    private var previewMode = false
    private var lastRefresh = Date.distantPast

    init(source: RevisionSource = .shared) { self.source = source }

    func refresh() async {
        guard !previewMode, Date().timeIntervalSince(lastRefresh) > 120 else { return }
        lastRefresh = Date()
        let loaded = await source.load()
        if loaded.topics != topics { topics = loaded.topics }
        if loaded.lastStudied != lastStudied { lastStudied = loaded.lastStudied }
    }

    /// Decks for a subject, narrowed to the stage the timetable names.
    func topics(for subject: RevisionSubject, stage: String? = nil) -> [RevisionTopic] {
        let matches = topics.filter { $0.subjectCode == subject.code }
        guard let stage else { return matches }
        let staged = matches.filter { $0.stage.localizedCaseInsensitiveContains(stage) }
        return staged.isEmpty ? matches : staged
    }

    func cardsDone(for subject: RevisionSubject) -> Int {
        topics(for: subject).reduce(0) { $0 + $1.cardsDone }
    }

    func seedForPreview(_ topics: [RevisionTopic], lastStudied: String? = nil) {
        previewMode = true
        self.topics = topics
        self.lastStudied = lastStudied
    }
}

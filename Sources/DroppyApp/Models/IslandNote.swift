import Foundation

/// One note or to-do. Everything after `isCompleted` came with the 2026-11-11
/// notes pass; older saved notes decode with those fields at their defaults.
struct IslandNote: Identifiable, Codable, Equatable {
    var id = UUID()
    /// The title line.
    var text: String
    var isImportant = false
    var isCompleted = false {
        didSet {
            guard isCompleted != oldValue else { return }
            completedAt = isCompleted ? Date() : nil
        }
    }
    var createdAt = Date()
    var completedAt: Date?
    /// When it's due. With `dueHasTime` false only the day counts.
    var dueAt: Date?
    var dueHasTime = true
    /// A snooze moves the reminder, never the due date.
    var remindAt: Date?
    /// The reminder time that already fired, so a relaunch doesn't repeat it.
    var remindedFor: Date?
    /// Free text under the title, any number of lines.
    var body = ""
    var checklist: [ChecklistItem] = []
    /// `#tags` from the title and body, lower-cased, kept in step by `refreshDerived`.
    var tags: [String] = []
    var attachments: [NoteAttachment] = []
    /// Hand ordering among notes that nothing else sorts.
    var sortIndex: Double = 0
    /// Set when the note was handed to an agent.
    var handoff: NoteHandoff?

    init(id: UUID = UUID(), text: String, isImportant: Bool = false, isCompleted: Bool = false, createdAt: Date = Date(),
         completedAt: Date? = nil, dueAt: Date? = nil, dueHasTime: Bool = true, body: String = "",
         checklist: [ChecklistItem] = [], attachments: [NoteAttachment] = [], sortIndex: Double = 0) {
        self.id = id
        self.text = text
        self.isImportant = isImportant
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.completedAt = completedAt ?? (isCompleted ? createdAt : nil)
        self.dueAt = dueAt
        self.dueHasTime = dueHasTime
        self.body = body
        self.checklist = checklist
        self.attachments = attachments
        self.sortIndex = sortIndex
        refreshDerived()
    }

    /// The time a reminder is due: a snooze if there is one, else the due time
    /// (9:00 on a day-only due date).
    var reminderTime: Date? {
        if let remindAt { return remindAt }
        guard let dueAt else { return nil }
        if dueHasTime { return dueAt }
        return Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: dueAt)
    }

    var checklistDone: Int { checklist.filter(\.done).count }

    /// Re-reads `#tags` after the text or body changed.
    mutating func refreshDerived() {
        tags = NoteText.tags(in: text + "\n" + body)
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, isImportant, isCompleted, createdAt, completedAt, dueAt, dueHasTime, remindAt, remindedFor,
             body, checklist, tags, attachments, sortIndex, handoff
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Every field is optional on disk so old notes and a single damaged value
        // cannot drop the whole note: a bad field falls back and the rest survives.
        // Collections below were already lenient; scalars must be too.
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        isImportant = (try? c.decodeIfPresent(Bool.self, forKey: .isImportant)) ?? false
        isCompleted = (try? c.decodeIfPresent(Bool.self, forKey: .isCompleted)) ?? false
        // Notes from before this field have no birthday; the distant past keeps them oldest.
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date(timeIntervalSinceReferenceDate: 0)
        completedAt = try? c.decodeIfPresent(Date.self, forKey: .completedAt)
        dueAt = try? c.decodeIfPresent(Date.self, forKey: .dueAt)
        dueHasTime = (try? c.decodeIfPresent(Bool.self, forKey: .dueHasTime)) ?? true
        remindAt = try? c.decodeIfPresent(Date.self, forKey: .remindAt)
        remindedFor = try? c.decodeIfPresent(Date.self, forKey: .remindedFor)
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? ""
        checklist = (try? c.decodeIfPresent([ChecklistItem].self, forKey: .checklist)) ?? []
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        attachments = (try? c.decodeIfPresent([NoteAttachment].self, forKey: .attachments)) ?? []
        sortIndex = (try? c.decodeIfPresent(Double.self, forKey: .sortIndex)) ?? 0
        handoff = try? c.decodeIfPresent(NoteHandoff.self, forKey: .handoff)
        if tags.isEmpty { refreshDerived() }
    }
}

struct ChecklistItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var done = false
}

/// Something captured with a note: a link, a file (kept by bookmark so a move
/// doesn't lose it) or a piece of text.
struct NoteAttachment: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case link, file, text }
    var id = UUID()
    var kind: Kind
    /// The link, or the file's path when it was attached.
    var url: URL?
    /// Security-scoped where macOS allows it, else a plain bookmark.
    var bookmark: Data?
    var text: String?

    static func link(_ url: URL) -> NoteAttachment { NoteAttachment(kind: .link, url: url) }
    static func snippet(_ text: String) -> NoteAttachment { NoteAttachment(kind: .text, text: text) }
    static func file(_ url: URL) -> NoteAttachment {
        let bookmark = (try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        return NoteAttachment(kind: .file, url: url, bookmark: bookmark)
    }

    /// "github.com" for a link, without "www.".
    var domain: String? {
        guard kind == .link, let host = url?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Where the file is now, following the bookmark if it moved.
    func resolvedFileURL() -> URL? {
        guard kind == .file else { return nil }
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) { return url }
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) { return url }
        }
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }
}

/// A note handed to an agent: who, where, and how to find the session it started.
struct NoteHandoff: Codable, Equatable {
    var tool: String
    var folder: String
    var launchedAt: Date
    /// Known up front for Claude Code (`--session-id`); others are matched by folder and time.
    var sessionID: String?
    /// When the page saw the agent finish, so it still reads finished after the session is gone.
    var finishedAt: Date?
}

/// Text rules shared by the model and the page.
enum NoteText {
    private static let tagStripRegex = try! NSRegularExpression(pattern: #"(?:^|(?<=\s))#[\p{L}\p{N}][\p{L}\p{N}_-]*"#)
    private static let tagCaptureRegex = try! NSRegularExpression(pattern: #"(?:^|(?<=\s))#([\p{L}\p{N}][\p{L}\p{N}_-]*)"#)

    /// The title as shown: `#tags` lifted out (they show as chips), spaces tidied.
    static func displayTitle(_ text: String) -> String {
        let stripped: String
        if text.contains("#") {
            let nsRange = NSRange(location: 0, length: (text as NSString).length)
            stripped = tagStripRegex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: "")
        } else {
            stripped = text
        }
        let tidy = stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return tidy.isEmpty ? text : tidy
    }

    /// Whether every word of `query` appears somewhere in the note: title,
    /// body, checklist, tags, or an attachment's name. Case and accents don't matter.
    static func matches(_ note: IslandNote, query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        guard !words.isEmpty else { return true }
        let haystack = ([note.text, note.body] + note.checklist.map(\.text) + note.tags.map { "#" + $0 }
            + note.attachments.compactMap { $0.domain ?? $0.url?.lastPathComponent ?? $0.text })
            .joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return words.allSatisfy { haystack.contains($0) }
    }

    /// `#tags`: letters, digits, `-` and `_`, after a space or at the start; lower-cased, unique, in order.
    static func tags(in text: String) -> [String] {
        guard text.contains("#") else { return [] }
        let range = NSRange(location: 0, length: (text as NSString).length)
        var seen = Set<String>()
        return tagCaptureRegex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range(at: 1), in: text) else { return nil }
            let tag = text[r].lowercased()
            return seen.insert(tag).inserted ? tag : nil
        }
    }
}

import Foundation

/// Incremental folded-document cache for Notes search. A note's searchable
/// text is expensive to case/diacritic-fold, while most notes are unchanged
/// between keystrokes. The cache keys by note identity and keeps the complete
/// value as invalidation input, so edited content can never reuse a stale
/// document. A typed query normally extends the previous one; because every
/// query word is required, those passes only need to re-check the previous
/// matches plus any newly inserted note.
@MainActor
final class NoteSearchIndex {
    private struct Entry {
        let note: IslandNote
        let document: String
    }

    private var cache: [UUID: Entry] = [:]
    private var lastFoldedQuery = ""
    private var lastMatchIDs: Set<UUID> = []
    private var hasQueryBase = false
    /// Test-visible complexity signal: rows actually checked by the latest
    /// query after prefix narrowing. Time remains diagnostic; this is the
    /// flake-proof proof that folded work and candidates are reused.
    private(set) var lastCandidateCount = 0

    func filter(_ notes: [IslandNote], query: String) -> [IslandNote] {
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = Self.foldedWords(query)
        guard !words.isEmpty else {
            lastFoldedQuery = ""
            lastMatchIDs = Set(notes.map(\.id))
            lastCandidateCount = 0
            hasQueryBase = true
            return notes
        }

        // Insertion or replacement invalidates narrowing: a brand-new note was
        // never tested against the broader query. Deletion needs no scan.
        var hasUnknownID = false
        for note in notes where cache[note.id] == nil {
            hasUnknownID = true
            break
        }
        let canNarrow = hasQueryBase && !hasUnknownID && foldedQuery.hasPrefix(lastFoldedQuery)
        let candidates = canNarrow ? notes.filter { lastMatchIDs.contains($0.id) } : notes
        lastCandidateCount = candidates.count

        var matches: [IslandNote] = []
        matches.reserveCapacity(candidates.count)
        for note in candidates {
            let entry: Entry
            if let cached = cache[note.id], cached.note == note {
                entry = cached
            } else {
                entry = Entry(note: note, document: Self.document(for: note))
                cache[note.id] = entry
            }
            if words.allSatisfy({ entry.document.contains($0) }) {
                matches.append(note)
            }
        }

        // Full passes see every live note, so use them to evict deleted ids.
        // Narrow passes deliberately keep the rest: backspacing may need them.
        if !canNarrow {
            cache = Dictionary(uniqueKeysWithValues: notes.compactMap { note in
                cache[note.id].map { (note.id, $0) }
            })
        } else if cache.count > max(64, notes.count * 2) {
            let live = Set(notes.map(\.id))
            cache = cache.filter { live.contains($0.key) }
        }

        lastFoldedQuery = foldedQuery
        lastMatchIDs = Set(matches.map(\.id))
        hasQueryBase = true
        return matches
    }

    static func foldedWords(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
    }

    /// Exactly the fields `NoteText.matches` searches: title, body, checklist,
    /// hash-prefixed tags, and attachment domain/file/text, newline-joined
    /// before one Unicode fold.
    static func document(for note: IslandNote) -> String {
        ([note.text, note.body] + note.checklist.map(\.text) + note.tags.map { "#" + $0 }
            + note.attachments.compactMap { $0.domain ?? $0.url?.lastPathComponent ?? $0.text })
            .joined(separator: "\n")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

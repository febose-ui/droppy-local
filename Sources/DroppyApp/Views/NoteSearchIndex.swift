import Darwin
import Foundation

/// Incremental folded-document cache for Notes search. A note's searchable
/// text is expensive to case/diacritic-fold, while most notes are unchanged
/// between keystrokes. The cache keys by note identity and keeps the complete
/// value as invalidation input, so edited content can never reuse a stale
/// document. A typed query normally extends the previous one; because every
/// query word is required, those passes only need to re-check the previous
/// matches unless a note was inserted or edited since it was cached.
@MainActor
final class NoteSearchIndex {
    private struct Entry {
        let note: IslandNote
        let document: String
        let utf8: [UInt8]
        let isASCII: Bool
    }

    private var cache: [UUID: Entry] = [:]
    private var lastFoldedQuery = ""
    private var lastMatchIDs: Set<UUID> = []
    private var hasQueryBase = false
    private struct OrderedCacheKey: Equatable {
        let revision: UInt64
        let query: String
        let tagFilter: String?
    }
    private var orderedCacheKey: OrderedCacheKey?
    private var orderedCacheValue: (pending: [IslandNote], done: [IslandNote]) = ([], [])
    /// Test-visible complexity signal: rows actually checked by the latest
    /// query after prefix narrowing. Time remains diagnostic; this is the
    /// flake-proof proof that folded work and candidates are reused.
    private(set) var lastCandidateCount = 0

    /// Cached `(pending, done)` ordering for `IslandNotesView`: typing in the
    /// composer, hovering, or selecting a row reuses the already-filtered and
    /// sorted lists in O(1) whenever `(revision, query, tagFilter)` is unchanged.
    func ordered(_ notes: [IslandNote], revision: UInt64, query: String, tagFilter: String?) -> (pending: [IslandNote], done: [IslandNote]) {
        let key = OrderedCacheKey(revision: revision, query: query, tagFilter: tagFilter)
        if orderedCacheKey == key {
            return orderedCacheValue
        }
        let filtered = filter(notes, query: query)
        let shown = tagFilter.map { tag in filtered.filter { $0.tags.contains(tag) } } ?? filtered
        let result = NoteDue.ordered(shown)
        orderedCacheKey = key
        orderedCacheValue = result
        return result
    }

    func filter(_ notes: [IslandNote], query: String) -> [IslandNote] {
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = Self.foldedWords(query)
        guard !words.isEmpty else {
            lastFoldedQuery = ""
            lastMatchIDs = []
            lastCandidateCount = 0
            hasQueryBase = false
            return notes
        }

        // Insertion or mutation invalidates narrowing: a brand-new or edited
        // note may now match the extended query even though its previous
        // version did not. Deletion needs no full scan.
        var needsFullScan = false
        for note in notes {
            guard let cached = cache[note.id], cached.note == note else {
                needsFullScan = true
                break
            }
        }
        let canNarrow = hasQueryBase && !needsFullScan && foldedQuery.hasPrefix(lastFoldedQuery)
        let candidates = canNarrow ? notes.filter { lastMatchIDs.contains($0.id) } : notes
        lastCandidateCount = candidates.count

        let preparedWords: [(text: String, utf8: [UInt8], isASCII: Bool)] = words.map { word in
            let bytes = Array(word.utf8)
            return (word, bytes, bytes.allSatisfy { $0 < 0x80 })
        }

        var matches: [IslandNote] = []
        matches.reserveCapacity(candidates.count)
        for note in candidates {
            let entry: Entry
            if let cached = cache[note.id], cached.note == note {
                entry = cached
            } else {
                let doc = Self.document(for: note)
                let bytes = Array(doc.utf8)
                entry = Entry(note: note, document: doc, utf8: bytes, isASCII: bytes.allSatisfy { $0 < 0x80 })
                cache[note.id] = entry
            }
            var allMatched = true
            for word in preparedWords {
                if entry.isASCII && word.isASCII {
                    let matched = word.utf8.withUnsafeBufferPointer { needle in
                        guard let needleBase = needle.baseAddress, !needle.isEmpty else { return true }
                        return ClipboardService.utf8Contains(entry.utf8, needleBase: needleBase, needleCount: needle.count)
                    }
                    if !matched { allMatched = false; break }
                } else if !entry.document.contains(word.text) {
                    allMatched = false
                    break
                }
            }
            if allMatched {
                matches.append(note)
            }
        }

        // Full passes see every live note, so use them to evict deleted ids.
        // Narrow passes deliberately keep the rest: backspacing may need them.
        if !canNarrow {
            var nextCache: [UUID: Entry] = [:]
            nextCache.reserveCapacity(notes.count)
            for note in notes {
                if let entry = cache[note.id] { nextCache[note.id] = entry }
            }
            cache = nextCache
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

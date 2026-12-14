import Foundation

/// Deterministic, side-effect-free scoring. Nothing here touches the desktop,
/// so it can be measured and asserted in a test with a fixed fixture list.
enum LauncherRanking {
    /// Operation counts for the pure ranking pass. Tests use these as a
    /// contention-proof complexity guard; wall or CPU time remains diagnostic.
    struct Metrics: Equatable, Sendable {
        var scoredCandidates = 0
        var positiveScores = 0
        var heapAppends = 0
        var heapReplacements = 0
    }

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
        var asciiFirstPrechecked = false
        if let firstScalar = query.text.unicodeScalars.first,
           firstScalar.isASCII,
           let byte = UInt8(exactly: firstScalar.value) {
            guard candidate.normalizedFieldsContainASCIIByte(byte) else { return 0 }
            asciiFirstPrechecked = true
        }
        return score(query: query,
              normalizedTitle: candidate.normalizedTitle,
              normalizedSubtitle: candidate.normalizedSubtitle,
              normalizedKeywords: candidate.normalizedKeywords,
              asciiFirstPrechecked: asciiFirstPrechecked)
    }

    private static func score(query: NormalizedQuery, normalizedTitle t: String,
                              normalizedSubtitle s: String, normalizedKeywords k: String,
                              asciiFirstPrechecked: Bool = false) -> Int {
        let q = query.text
        guard !q.isEmpty else { return 0 }

        // Necessary-condition rejection before the several Unicode-aware
        // substring probes below: if no searchable field even contains the
        // query's first character, none of those probes can match. ASCII is
        // scanned at UTF-8 byte level, which is safe because ASCII bytes never
        // occur inside a multi-byte UTF-8 scalar.
        if !asciiFirstPrechecked, let firstScalar = q.unicodeScalars.first {
            if firstScalar.isASCII, let byte = UInt8(exactly: firstScalar.value) {
                if !t.utf8.contains(byte), !s.utf8.contains(byte), !k.utf8.contains(byte) { return 0 }
            } else if let first = q.first, !t.contains(first), !s.contains(first), !k.contains(first) {
                return 0
            }
        }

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
        if q.count > 1, let first = q.first, t.contains(first), isSubsequence(q, in: t) { return 8 }
        return 0
    }

    /// Heap entries stay small: copying an index and score during sift
    /// operations is far cheaper than copying the whole candidate value. The
    /// candidate array is only read for comparisons and final materialisation.
    private struct ScoredCandidate {
        let index: Int
        let score: Int
    }

    private static func precedes(_ lhs: ScoredCandidate, _ rhs: ScoredCandidate, in candidates: [LauncherCandidate]) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        let left = candidates[lhs.index]
        let right = candidates[rhs.index]
        let leftKey = left.normalizedTitle
        let rightKey = right.normalizedTitle
        if leftKey != rightKey { return leftKey < rightKey }
        let leftID = "\(left.group.rawValue).\(left.id)"
        let rightID = "\(right.group.rawValue).\(right.id)"
        return leftID < rightID
    }

    /// Inverse ranking order used by the bounded worst-first heap. The heap is
    /// only a selection structure; final display order still comes from sorting
    /// its survivors with `precedes`, so ties and exact ordering are unchanged.
    private static func isWorse(_ lhs: ScoredCandidate, than rhs: ScoredCandidate, in candidates: [LauncherCandidate]) -> Bool {
        precedes(rhs, lhs, in: candidates)
    }

    private static func siftUp(_ heap: inout [ScoredCandidate], from start: Int, in candidates: [LauncherCandidate]) {
        var child = start
        while child > 0 {
            let parent = (child - 1) / 2
            guard isWorse(heap[child], than: heap[parent], in: candidates) else { return }
            heap.swapAt(child, parent)
            child = parent
        }
    }

    private static func siftDown(_ heap: inout [ScoredCandidate], from start: Int, in candidates: [LauncherCandidate]) {
        var parent = start
        while true {
            let left = parent * 2 + 1
            let right = left + 1
            var worst = parent
            if left < heap.count, isWorse(heap[left], than: heap[worst], in: candidates) { worst = left }
            if right < heap.count, isWorse(heap[right], than: heap[worst], in: candidates) { worst = right }
            guard worst != parent else { return }
            heap.swapAt(parent, worst)
            parent = worst
        }
    }

    private static func pushWorstFirst(_ entry: ScoredCandidate, into heap: inout [ScoredCandidate], in candidates: [LauncherCandidate]) {
        heap.append(entry)
        siftUp(&heap, from: heap.count - 1, in: candidates)
    }

    private static func replaceWorst(in heap: inout [ScoredCandidate], with entry: ScoredCandidate, in candidates: [LauncherCandidate]) {
        guard !heap.isEmpty else { return }
        heap[0] = entry
        siftDown(&heap, from: 0, in: candidates)
    }

    /// Scores, filters, orders and caps candidates in one pure step. Only the
    /// bounded result pool is materialised as display rows: constructing an
    /// interpolated row id for every one of thousands of misses or low scores
    /// is avoidable allocation work on each keystroke.
    static func ranked(
        _ candidates: [LauncherCandidate],
        query: String,
        cap: Int = LauncherLimits.maxResults
    ) -> [LauncherItem] {
        rankedWithMetrics(candidates, query: query, cap: cap).items
    }

    static func rankedWithMetrics(
        _ candidates: [LauncherCandidate],
        query: String,
        cap: Int = LauncherLimits.maxResults
    ) -> (items: [LauncherItem], metrics: Metrics) {
        let limit = max(0, min(cap, LauncherLimits.rankingPool))
        guard limit > 0 else { return ([], Metrics()) }
        let folded = NormalizedQuery(query)
        var metrics = Metrics()
        var best: [ScoredCandidate] = []
        best.reserveCapacity(limit)
        for (index, candidate) in candidates.enumerated() {
            metrics.scoredCandidates += 1
            let value = score(query: folded, candidate: candidate)
            guard value > 0 else { continue }
            metrics.positiveScores += 1
            let entry = ScoredCandidate(index: index, score: value)
            if best.count < limit {
                metrics.heapAppends += 1
                pushWorstFirst(entry, into: &best, in: candidates)
            } else if precedes(entry, best[0], in: candidates) {
                metrics.heapReplacements += 1
                replaceWorst(in: &best, with: entry, in: candidates)
            }
        }
        let items = best.sorted(by: { precedes($0, $1, in: candidates) }).map {
            LauncherItem(candidates[$0.index], score: $0.score)
        }
        return (items, metrics)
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

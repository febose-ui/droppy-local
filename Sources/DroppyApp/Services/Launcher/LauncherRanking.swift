import Darwin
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
        struct Word {
            let text: String
            let utf8: [UInt8]
            let asciiLow: UInt64
            let asciiHigh: UInt64
            let isASCII: Bool
        }
        let text: String
        let utf8: [UInt8]
        let words: [String]
        let wordData: [Word]
        let asciiLow: UInt64
        let asciiHigh: UInt64
        let isASCII: Bool

        init(_ raw: String) {
            let normalized = LauncherRanking.normalize(raw)
            text = normalized
            let bytes = Array(normalized.utf8)
            utf8 = bytes
            var low: UInt64 = 0
            var high: UInt64 = 0
            var ascii = true
            for byte in bytes {
                if byte < 64 { low |= UInt64(1) << UInt64(byte) }
                else if byte < 128 { high |= UInt64(1) << UInt64(byte - 64) }
                else { ascii = false }
            }
            asciiLow = low
            asciiHigh = high
            isASCII = ascii
            let splitWords = normalized.split(separator: " ").map(String.init)
            words = splitWords
            wordData = splitWords.map { word in
                let wBytes = Array(word.utf8)
                var wLow: UInt64 = 0
                var wHigh: UInt64 = 0
                var wASCII = true
                for byte in wBytes {
                    if byte < 64 { wLow |= UInt64(1) << UInt64(byte) }
                    else if byte < 128 { wHigh |= UInt64(1) << UInt64(byte - 64) }
                    else { wASCII = false }
                }
                return Word(text: word, utf8: wBytes, asciiLow: wLow, asciiHigh: wHigh, isASCII: wASCII)
            }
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

    /// Hot path: the candidate's folded fields and 128-bit ASCII mask were
    /// computed at construction.
    static func score(query: NormalizedQuery, candidate: LauncherCandidate) -> Int {
        guard !query.text.isEmpty else { return 0 }
        // Necessary-condition bitmask rejection before touching any string:
        // - Single-word queries require EVERY ASCII byte of the query to appear
        //   somewhere in the candidate (covers equality, prefix, word prefix,
        //   substring, initials, and subsequence).
        // - Multi-word queries can match via ANY individual word, so reject only
        //   when NO word's ASCII byte mask is present.
        if query.wordData.count <= 1 {
            guard candidate.normalizedFieldsContainASCIIMask(low: query.asciiLow, high: query.asciiHigh) else {
                return 0
            }
        } else {
            var anyWordPossible = false
            for word in query.wordData {
                if candidate.normalizedFieldsContainASCIIMask(low: word.asciiLow, high: word.asciiHigh) {
                    anyWordPossible = true
                    break
                }
            }
            guard anyWordPossible else { return 0 }
        }
        if query.isASCII && candidate.normalizedIsASCII {
            return scoreASCII(query: query, candidate: candidate)
        }
        return score(query: query,
                     normalizedTitle: candidate.normalizedTitle,
                     normalizedSubtitle: candidate.normalizedSubtitle,
                     normalizedKeywords: candidate.normalizedKeywords,
                     asciiFirstPrechecked: true)
    }

    private enum MatchQuality {
        case none, contains, wordPrefix, prefix, exact
    }

    /// Single-pass zero-copy UTF-8 scan answering exact, prefix, word-prefix,
    /// and substring containment in one `memmem` pass instead of four.
    private static func asciiFieldMatch(_ text: String, needle: [UInt8]) -> MatchQuality {
        let nCount = needle.count
        guard nCount > 0 else { return .none }
        let found: MatchQuality? = text.utf8.withContiguousStorageIfAvailable { hBuf in
            let total = hBuf.count
            guard total >= nCount, let hBase = hBuf.baseAddress else { return .none }
            return needle.withUnsafeBufferPointer { nBuf in
                guard let nBase = nBuf.baseAddress else { return .none }
                guard let first = memmem(hBase, total, nBase, nCount) else { return .none }
                let firstPos = UnsafePointer(first.assumingMemoryBound(to: UInt8.self)) - hBase
                if firstPos == 0 {
                    return total == nCount ? .exact : .prefix
                }
                if hBase[firstPos - 1] == 0x20 { return .wordPrefix }
                var offset = firstPos + 1
                while total - offset >= nCount {
                    guard let next = memmem(hBase + offset, total - offset, nBase, nCount) else { break }
                    let pos = UnsafePointer(next.assumingMemoryBound(to: UInt8.self)) - hBase
                    if hBase[pos - 1] == 0x20 { return .wordPrefix }
                    offset = pos + 1
                }
                return .contains
            }
        }
        if let found { return found }
        var copy = text
        return copy.withUTF8 { hBuf in
            let total = hBuf.count
            guard total >= nCount, let hBase = hBuf.baseAddress else { return .none }
            return needle.withUnsafeBufferPointer { nBuf in
                guard let nBase = nBuf.baseAddress else { return .none }
                guard let first = memmem(hBase, total, nBase, nCount) else { return .none }
                let firstPos = UnsafePointer(first.assumingMemoryBound(to: UInt8.self)) - hBase
                if firstPos == 0 {
                    return total == nCount ? .exact : .prefix
                }
                if hBase[firstPos - 1] == 0x20 { return .wordPrefix }
                var offset = firstPos + 1
                while total - offset >= nCount {
                    guard let next = memmem(hBase + offset, total - offset, nBase, nCount) else { break }
                    let pos = UnsafePointer(next.assumingMemoryBound(to: UInt8.self)) - hBase
                    if hBase[pos - 1] == 0x20 { return .wordPrefix }
                    offset = pos + 1
                }
                return .contains
            }
        }
    }

    private static func asciiContains(_ text: String, _ needle: [UInt8]) -> Bool {
        let nCount = needle.count
        guard nCount > 0 else { return false }
        let fast: Bool? = text.utf8.withContiguousStorageIfAvailable { hBuf in
            guard hBuf.count >= nCount, let hBase = hBuf.baseAddress else { return false }
            return needle.withUnsafeBufferPointer { nBuf in
                guard let nBase = nBuf.baseAddress else { return false }
                return memmem(hBase, hBuf.count, nBase, nCount) != nil
            }
        }
        if let fast { return fast }
        var copy = text
        return copy.withUTF8 { hBuf in
            guard hBuf.count >= nCount, let hBase = hBuf.baseAddress else { return false }
            return needle.withUnsafeBufferPointer { nBuf in
                guard let nBase = nBuf.baseAddress else { return false }
                return memmem(hBase, hBuf.count, nBase, nCount) != nil
            }
        }
    }

    /// Pure UTF-8 byte scoring when both the normalized query and candidate
    /// fields are 7-bit ASCII: per-field 128-bit bitmasks plus at most one
    /// zero-copy `memmem` pass per matching field.
    private static func scoreASCII(
        query: NormalizedQuery,
        candidate: LauncherCandidate
    ) -> Int {
        let qBytes = query.utf8
        let qLen = qBytes.count
        guard qLen > 0 else { return 0 }
        let qLow = query.asciiLow
        let qHigh = query.asciiHigh

        let titleMayMatch = (candidate.titleASCIILow & qLow) == qLow && (candidate.titleASCIIHigh & qHigh) == qHigh
        var titleContains = false
        if titleMayMatch {
            switch asciiFieldMatch(candidate.normalizedTitle, needle: qBytes) {
            case .exact: return 130
            case .prefix: return 110 - min(max(candidate.normalizedTitle.utf8.count - qLen, 0), 20)
            case .wordPrefix: return 92
            case .contains: titleContains = true
            case .none: break
            }
        }

        let subtitleMayMatch = (candidate.subtitleASCIILow & qLow) == qLow && (candidate.subtitleASCIIHigh & qHigh) == qHigh
        var subtitleMatch: MatchQuality = .none
        if subtitleMayMatch {
            subtitleMatch = asciiFieldMatch(candidate.normalizedSubtitle, needle: qBytes)
            switch subtitleMatch {
            case .exact, .prefix, .wordPrefix: return 74
            case .contains, .none: break
            }
        }

        if titleContains { return 60 }

        let keywordsMayMatch = (candidate.keywordsASCIILow & qLow) == qLow && (candidate.keywordsASCIIHigh & qHigh) == qHigh
        if keywordsMayMatch {
            switch asciiFieldMatch(candidate.normalizedKeywords, needle: qBytes) {
            case .exact, .prefix, .wordPrefix: return 44
            case .contains: return 34
            case .none: break
            }
        }

        if subtitleMatch == .contains { return 24 }

        if query.wordData.count > 1 {
            var matched = 0
            for word in query.wordData {
                let wLow = word.asciiLow
                let wHigh = word.asciiHigh
                guard candidate.normalizedFieldsContainASCIIMask(low: wLow, high: wHigh) else { continue }
                if ((candidate.titleASCIILow & wLow) == wLow && (candidate.titleASCIIHigh & wHigh) == wHigh
                    && asciiContains(candidate.normalizedTitle, word.utf8))
                    || ((candidate.subtitleASCIILow & wLow) == wLow && (candidate.subtitleASCIIHigh & wHigh) == wHigh
                        && asciiContains(candidate.normalizedSubtitle, word.utf8))
                    || ((candidate.keywordsASCIILow & wLow) == wLow && (candidate.keywordsASCIIHigh & wHigh) == wHigh
                        && asciiContains(candidate.normalizedKeywords, word.utf8)) {
                    matched += 1
                }
            }
            if matched > 0 { return 12 + matched * 6 }
        }
        if qLen > 1, titleMayMatch {
            if asciiHasInitialsPrefix(qBytes, in: candidate.normalizedTitle) { return 16 }
            if asciiIsSubsequence(qBytes, in: candidate.normalizedTitle) { return 8 }
        }
        return 0
    }

    private static func asciiHasInitialsPrefix(_ needle: [UInt8], in text: String) -> Bool {
        var nIdx = 0
        let nCount = needle.count
        var atWordStart = true
        for byte in text.utf8 {
            if byte == 0x20 {
                atWordStart = true
            } else if atWordStart {
                atWordStart = false
                if byte != needle[nIdx] { return false }
                nIdx += 1
                if nIdx == nCount { return true }
            }
        }
        return nIdx == nCount
    }

    private static func asciiIsSubsequence(_ needle: [UInt8], in text: String) -> Bool {
        var nIdx = 0
        let nCount = needle.count
        guard nCount > 0 else { return true }
        var target = needle[0]
        for byte in text.utf8 {
            if byte == target {
                nIdx += 1
                if nIdx == nCount { return true }
                target = needle[nIdx]
            }
        }
        return false
    }

    private static func score(query: NormalizedQuery, normalizedTitle t: String,
                              normalizedSubtitle s: String, normalizedKeywords k: String,
                              asciiFirstPrechecked: Bool = false) -> Int {
        let q = query.text
        guard !q.isEmpty else { return 0 }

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
        if left.group.rawValue != right.group.rawValue { return left.group.rawValue < right.group.rawValue }
        return left.id < right.id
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

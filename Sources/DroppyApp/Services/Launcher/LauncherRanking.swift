import Foundation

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

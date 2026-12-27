import AppKit
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    /// Computes (or reuses) the filtered list without eagerly allocating a
    /// parallel `[UUID]` array unless a caller specifically asks for IDs.
    func ensureFilteredCache() -> [ClipboardItem] {
        pruneExpiredForDisplay()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinnedFirst = defaults.string(forKey: SettingsKey.clipboardPinnedOrder) != "After favorites"
        let key = FilteredCacheKey(revision: itemsRevision, query: q, filter: selectedFilter, pinnedFirst: pinnedFirst)
        if filteredCacheKey == key {
            return filteredCacheItems
        }

        let history = items
        var result: [ClipboardItem]
        if q.isEmpty {
            result = selectedFilter == .all ? history : history.filter { $0.type == selectedFilter }
            narrowingRevision = itemsRevision
            narrowingQuery = ""
            narrowingTypeFilter = selectedFilter
            narrowingResult = []
        } else {
            let foldedQuery = Self.foldedForSearch(q)
            let queryUTF8 = Array(foldedQuery.utf8)
            var qLow: UInt64 = 0
            var qHigh: UInt64 = 0
            var queryIsASCII = true
            for byte in queryUTF8 {
                if byte < 64 { qLow |= UInt64(1) << UInt64(byte) }
                else if byte < 128 { qHigh |= UInt64(1) << UInt64(byte - 64) }
                else { queryIsASCII = false }
            }
            // Typing forward only narrows: a clip that did not contain the
            // shorter query cannot contain the longer one, so the survivors
            // of the previous pass are the whole search space. The type
            // filter and the item revision must match for that to hold.
            let canNarrow = narrowingRevision == itemsRevision
                && narrowingTypeFilter == selectedFilter
                && !narrowingQuery.isEmpty
                && foldedQuery.hasPrefix(narrowingQuery)
            let documents = searchDocuments()
            let filter = selectedFilter
            lastSearchCandidateCount = canNarrow ? narrowingResult.count : history.count
            let matches: [Int]
            if queryIsASCII {
                let needLow = qLow
                let needHigh = qHigh
                matches = queryUTF8.withUnsafeBufferPointer { needle in
                    guard let needleBase = needle.baseAddress, !needle.isEmpty else { return [] }
                    if canNarrow {
                        var out: [Int] = []
                        out.reserveCapacity(narrowingResult.count)
                        for idx in narrowingResult {
                            let doc = documents[idx]
                            if doc.isASCII {
                                if (doc.asciiLow & needLow) == needLow,
                                   (doc.asciiHigh & needHigh) == needHigh,
                                   Self.utf8Contains(doc.utf8, needleBase: needleBase, needleCount: needle.count) {
                                    out.append(idx)
                                }
                            } else if doc.text.contains(foldedQuery) {
                                out.append(idx)
                            }
                        }
                        return out
                    } else {
                        var out: [Int] = []
                        for idx in history.indices {
                            if filter != .all, history[idx].type != filter { continue }
                            let doc = documents[idx]
                            if doc.isASCII {
                                if (doc.asciiLow & needLow) == needLow,
                                   (doc.asciiHigh & needHigh) == needHigh,
                                   Self.utf8Contains(doc.utf8, needleBase: needleBase, needleCount: needle.count) {
                                    out.append(idx)
                                }
                            } else if doc.text.contains(foldedQuery) {
                                out.append(idx)
                            }
                        }
                        return out
                    }
                }
            } else if canNarrow {
                matches = narrowingResult.filter { documents[$0].text.contains(foldedQuery) }
            } else {
                matches = history.indices.filter {
                    (filter == .all || history[$0].type == filter) && documents[$0].text.contains(foldedQuery)
                }
            }
            result = matches.map { history[$0] }
            narrowingRevision = itemsRevision
            narrowingQuery = foldedQuery
            narrowingTypeFilter = selectedFilter
            narrowingResult = matches
        }
        result = Self.ordered(result, pinnedFirst: pinnedFirst)
        filteredCacheKey = key
        filteredCacheItems = result
        filteredRevision &+= 1
        filteredCacheIDs = []
        return result
    }

    func filteredSnapshot() -> (items: [ClipboardItem], ids: [UUID]) {
        let items = ensureFilteredCache()
        if filteredCacheIDsRevision != filteredRevision || filteredCacheIDs.count != items.count {
            filteredCacheIDs = items.map(\.id)
            filteredCacheIDsRevision = filteredRevision
        }
        return (items, filteredCacheIDs)
    }

    public var filteredItems: [ClipboardItem] {
        ensureFilteredCache()
    }

    /// Stable row identities for animation transactions. Materialized lazily
    /// beside the filtered snapshot so body evaluations that only need O(1)
    /// `filteredRevision` never allocate a `[UUID]` array.
    var filteredItemIDs: [UUID] {
        filteredSnapshot().ids
    }

    nonisolated static let posixSearchLocale = Locale(identifier: "en_US_POSIX")

    nonisolated static func searchText(_ text: String, contains query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                   locale: posixSearchLocale) != nil
    }

    nonisolated static func foldedForSearch(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: posixSearchLocale)
    }

    nonisolated static func utf8Contains(
        _ haystack: [UInt8],
        needleBase: UnsafePointer<UInt8>,
        needleCount: Int
    ) -> Bool {
        guard haystack.count >= needleCount else { return false }
        return haystack.withUnsafeBufferPointer { hay in
            guard let hayBase = hay.baseAddress else { return false }
            return memmem(hayBase, hay.count, needleBase, needleCount) != nil
        }
    }

    /// One index-aligned document per live clip. Reuse the folded strings
    /// across mutations by identity and tag, without a dictionary lookup
    /// per candidate on every keystroke. Rebuilding drops retired identities.
    private func searchDocuments() -> [SearchDocument] {
        if searchDocumentRevision == itemsRevision { return searchDocumentCache }
        var previous: [ClipboardSearchDocumentKey: SearchDocument] = [:]
        previous.reserveCapacity(searchDocumentCache.count)
        for doc in searchDocumentCache where previous[doc.key] == nil {
            previous[doc.key] = doc
        }
        var next: [SearchDocument] = []
        next.reserveCapacity(items.count)
        for item in items {
            let key = ClipboardSearchDocumentKey(id: item.id, tag: item.tag)
            if let cached = previous[key] {
                next.append(cached)
                continue
            }
            let combined: String
            if item.detail == nil, item.tag == nil, item.filePaths == nil {
                combined = item.text
            } else {
                var parts = [item.text]
                if let detail = item.detail { parts.append(detail) }
                if let tag = item.tag { parts.append(tag) }
                if let filePaths = item.filePaths { parts.append(contentsOf: filePaths) }
                combined = parts.joined(separator: "\n")
            }
            let folded = Self.foldedForSearch(combined)
            let utf8 = Array(folded.utf8)
            var low: UInt64 = 0
            var high: UInt64 = 0
            var isASCII = true
            for byte in utf8 {
                if byte < 64 { low |= UInt64(1) << UInt64(byte) }
                else if byte < 128 { high |= UInt64(1) << UInt64(byte - 64) }
                else { isASCII = false }
            }
            next.append(SearchDocument(key: key, text: folded, utf8: utf8, asciiLow: low, asciiHigh: high, isASCII: isASCII))
        }
        searchDocumentCache = next
        searchDocumentRevision = itemsRevision
        return searchDocumentCache
    }

    /// Pinned and favorite clips lead, otherwise newest first, as they arrive.
    static func ordered(_ items: [ClipboardItem], pinnedFirst: Bool) -> [ClipboardItem] {
        var bothCount = 0
        var pinnedCount = 0
        var starredCount = 0
        for item in items {
            if item.isPinned {
                if item.isStarred { bothCount += 1 } else { pinnedCount += 1 }
            } else if item.isStarred {
                starredCount += 1
            }
        }
        // Fast path: when nothing is pinned or starred, history order is
        // already final — avoid copying 5,000 structs on first render.
        if bothCount == 0 && pinnedCount == 0 && starredCount == 0 {
            return items
        }
        var both: [ClipboardItem] = []
        var pinned: [ClipboardItem] = []
        var starred: [ClipboardItem] = []
        var regular: [ClipboardItem] = []
        both.reserveCapacity(bothCount)
        pinned.reserveCapacity(pinnedCount)
        starred.reserveCapacity(starredCount)
        regular.reserveCapacity(items.count - bothCount - pinnedCount - starredCount)
        for item in items {
            if item.isPinned, item.isStarred {
                both.append(item)
            } else if item.isPinned {
                pinned.append(item)
            } else if item.isStarred {
                starred.append(item)
            } else {
                regular.append(item)
            }
        }
        var out: [ClipboardItem] = []
        out.reserveCapacity(items.count)
        out.append(contentsOf: both)
        if pinnedFirst {
            out.append(contentsOf: pinned)
            out.append(contentsOf: starred)
        } else {
            out.append(contentsOf: starred)
            out.append(contentsOf: pinned)
        }
        out.append(contentsOf: regular)
        return out
    }

    public func setTag(_ tag: String?, on item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].tag = tag
        saveItems()
    }

    public func count(for type: ClipboardItemType) -> Int {
        if countCacheRevision != itemsRevision {
            var counts: [ClipboardItemType: Int] = [.all: items.count]
            for item in items {
                counts[item.type, default: 0] += 1
            }
            countCache = counts
            countCacheRevision = itemsRevision
        }
        return countCache[type] ?? 0
    }

    /// Today's file-backed clips in history order, cached across body evaluations
    /// while `itemsRevision` and the calendar day are unchanged.
    func todaysFiles(now: Date = Date(), calendar: Calendar = .current) -> [ClipboardItem] {
        let startOfDay = calendar.startOfDay(for: now)
        let key = TodaysFilesCacheKey(
            revision: itemsRevision,
            startOfDay: startOfDay,
            calendarIdentifier: calendar.identifier,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
        if todaysFilesCacheKey == key {
            return todaysFilesCacheItems
        }
        let filtered = Self.todaysFileClips(items, now: now, calendar: calendar)
        todaysFilesCacheKey = key
        todaysFilesCacheItems = filtered
        todaysFilesCacheIDs = []
        return filtered
    }

    /// Cached `(items, ids)` pair for Today's Files so repeated SwiftUI body
    /// evaluations never allocate a fresh `[UUID]` array via `.map(\.id)`.
    func todaysFilesSnapshot(now: Date = Date(), calendar: Calendar = .current) -> (items: [ClipboardItem], ids: [UUID]) {
        let current = todaysFiles(now: now, calendar: calendar)
        if todaysFilesCacheIDs.count != current.count {
            todaysFilesCacheIDs = current.map(\.id)
        }
        return (current, todaysFilesCacheIDs)
    }

    /// The one filter behind Today's Files: file-backed clips stamped inside
    /// the calendar day. The cached instance method above and the page's pure
    /// helper both use it so their boundaries can never drift apart.
    nonisolated static func todaysFileClips(_ items: [ClipboardItem], now: Date = Date(), calendar: Calendar = .current) -> [ClipboardItem] {
        let startOfDay = calendar.startOfDay(for: now)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86_400)
        return items.filter {
            $0.date >= startOfDay && $0.date < nextDay && DropRecipeSession.isFileTrayBacked($0)
        }
    }
}

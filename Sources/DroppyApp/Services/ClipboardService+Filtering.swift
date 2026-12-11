import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    func filteredSnapshot() -> (items: [ClipboardItem], ids: [UUID]) {
        pruneExpiredForDisplay()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinnedFirst = defaults.string(forKey: SettingsKey.clipboardPinnedOrder) != "After favorites"
        let key = FilteredCacheKey(revision: itemsRevision, query: q, filter: selectedFilter, pinnedFirst: pinnedFirst)
        if filteredCacheKey == key {
            return (filteredCacheItems, filteredCacheIDs)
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
            if canNarrow {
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
        filteredCacheIDs = result.map(\.id)
        return (result, filteredCacheIDs)
    }

    public var filteredItems: [ClipboardItem] {
        filteredSnapshot().items
    }

    /// Stable row identities for animation transactions. Keeping these beside
    /// the filtered snapshot avoids a second full pass through the history on
    /// every SwiftUI body evaluation.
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

    /// One index-aligned document per live clip. Reuse the folded strings
    /// across mutations by identity and tag, without a dictionary lookup
    /// per candidate on every keystroke. Rebuilding drops retired identities.
    private func searchDocuments() -> [(key: ClipboardSearchDocumentKey, text: String)] {
        if searchDocumentRevision == itemsRevision { return searchDocumentCache }
        let previous = Dictionary(searchDocumentCache.map { ($0.key, $0.text) },
                                  uniquingKeysWith: { first, _ in first })
        searchDocumentCache = items.map { item in
            let key = ClipboardSearchDocumentKey(id: item.id, tag: item.tag)
            if let cached = previous[key] { return (key, cached) }
            var parts = [item.text]
            if let detail = item.detail { parts.append(detail) }
            if let tag = item.tag { parts.append(tag) }
            if let filePaths = item.filePaths { parts.append(contentsOf: filePaths) }
            return (key, Self.foldedForSearch(parts.joined(separator: "\n")))
        }
        searchDocumentRevision = itemsRevision
        return searchDocumentCache
    }

    /// Pinned and favorite clips lead, otherwise newest first, as they arrive.
    static func ordered(_ items: [ClipboardItem], pinnedFirst: Bool) -> [ClipboardItem] {
        var both: [ClipboardItem] = []
        var pinned: [ClipboardItem] = []
        var starred: [ClipboardItem] = []
        var regular: [ClipboardItem] = []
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
        return pinnedFirst ? (both + pinned + starred + regular) : (both + starred + pinned + regular)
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
        return filtered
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

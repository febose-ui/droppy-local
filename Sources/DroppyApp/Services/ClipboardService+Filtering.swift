import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    func filteredSnapshot() -> (items: [ClipboardItem], ids: [UUID]) {
        pruneExpiredForDisplay()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinnedFirst = defaults.string(forKey: "settings.clipboard.pinnedOrder") != "After favorites"
        let key = FilteredCacheKey(revision: itemsRevision, query: q, filter: selectedFilter, pinnedFirst: pinnedFirst)
        if filteredCacheKey == key {
            return (filteredCacheItems, filteredCacheIDs)
        }

        var result = items
        if selectedFilter != .all {
            result = result.filter { $0.type == selectedFilter }
        }
        if !q.isEmpty {
            let foldedQuery = Self.foldedForSearch(q)
            result = result.filter { searchDocument(for: $0).contains(foldedQuery) }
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

    /// Search the same fields as before, but fold each clip's immutable text
    /// once instead of paying case/diacritic-insensitive comparison setup for
    /// every keystroke. Text, detail and filePaths cannot change for one clip
    /// identity, so the cache key only has to follow the editable tag. Hashing
    /// two small fields instead of every searchable string is the point: a
    /// 5,000-clip search must not spend its frame rehashing the history.
    func searchDocument(for item: ClipboardItem) -> String {
        let key = ClipboardSearchDocumentKey(id: item.id, tag: item.tag)
        if let cached = searchDocumentCache[key] { return cached }
        var parts = [item.text]
        if let detail = item.detail { parts.append(detail) }
        if let tag = item.tag { parts.append(tag) }
        if let filePaths = item.filePaths { parts.append(contentsOf: filePaths) }
        let folded = Self.foldedForSearch(parts.joined(separator: "\n"))
        if searchDocumentCache.count > max(1_000, items.count * 2) { searchDocumentCache.removeAll(keepingCapacity: true) }
        searchDocumentCache[key] = folded
        return folded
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
}

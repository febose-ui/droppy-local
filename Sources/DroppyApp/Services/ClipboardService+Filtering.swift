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
            result = result.filter {
                Self.searchText($0.text, contains: q)
                    || ($0.filePaths?.contains { Self.searchText($0, contains: q) } ?? false)
                    || ($0.detail.map { Self.searchText($0, contains: q) } ?? false)
                    || ($0.tag.map { Self.searchText($0, contains: q) } ?? false)
            }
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

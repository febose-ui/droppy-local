import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    /// Makes a folder identity from a name. No IO: callers keep the value and
    /// save it with the tray.
    static func newFolder(name: String, path: String? = nil) -> Folder {
        Folder(id: "folder-\(UUID().uuidString)", name: name, path: path ?? name)
    }

    /// Pure: items in any of `ids`, distinct by path and in store order.
    nonisolated static func gather(ids: Set<String>, from items: [Item], into result: inout [Item]) {
        var seen = Set(result.map(\.path))
        for item in items where item.folderID.map({ ids.contains($0) }) ?? false {
            guard seen.insert(item.path).inserted else { continue }
            result.append(item)
        }
    }

    /// Pure: the members of one folder, distinct by path.
    nonisolated static func members(inFolder id: String, from items: [Item]) -> [Item] {
        var result: [Item] = []
        gather(ids: [id], from: items, into: &result)
        return result
    }

    /// Pure: drops this folder header and removes its items from `items`.
    /// Source files on disk are not touched.
    @discardableResult
    static func removeFolder(_ id: String, folders: inout [Folder], from items: inout [Item]) -> [Item] {
        let removed = members(inFolder: id, from: items)
        folders.removeAll { $0.id == id }
        items.removeAll { $0.folderID == id }
        return removed
    }

    // MARK: - Optional floating-tray sync

    /// Bounded union: primary entries keep their order, a duplicate identity
    /// keeps the pin from either side. `source` (the original behind a private
    /// copy) is the identity, so a copied and a direct entry of one file stay
    /// a single entry.
    static func union(_ primary: [Item], _ secondary: [Item], limit: Int = ShelfTrayStore.syncLimit) -> [Item] {
        var result: [Item] = []
        var indexByKey: [String: Int] = [:]
        for item in primary + secondary {
            let identity = item.source ?? item.path
            if let index = indexByKey[identity] {
                if item.pinned && !result[index].pinned { result[index].pinned = true }
                continue
            }
            indexByKey[identity] = result.count
            result.append(item)
        }
        return Array(result.prefix(max(0, limit)))
    }

    static func unionPaths(_ primary: [String], _ secondary: [String], limit: Int = ShelfTrayStore.syncLimit) -> [String] {
        var seen = Set<String>()
        return (primary + secondary).filter { seen.insert($0).inserted }.prefix(max(0, limit)).map { $0 }
    }

    static func unionFolders(_ primary: [Folder], _ secondary: [Folder], limit: Int = ShelfTrayStore.syncLimit) -> [Folder] {
        var ids = Set<String>()
        var paths = Set<String>()
        return (primary + secondary)
            .filter { ids.insert($0.id).inserted && paths.insert($0.path).inserted }
            .prefix(max(0, limit)).map { $0 }
    }
}

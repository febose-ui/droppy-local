import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The tray surface's folder layout: a section per folder with its members,
/// then the loose files. Pure so the view and its tests share the grouping.
enum TrayFolderGrouping {
    struct Section: Identifiable, Equatable {
        /// `nil` marks the loose-files section, which always renders last.
        let folder: ShelfTrayStore.Folder?
        let items: [ShelfTrayStore.Item]
        var id: String { folder?.id ?? "loose" }
    }

    static func sections(folders: [ShelfTrayStore.Folder], items: [ShelfTrayStore.Item]) -> [Section] {
        var result: [Section] = []
        for folder in folders {
            let members = ShelfTrayStore.members(inFolder: folder.id, from: items)
            // An emptied group leaves no header to drop onto; the folder row
            // itself stays in `folders` until it is removed or gains members.
            guard !members.isEmpty else { continue }
            result.append(Section(folder: folder, items: members))
        }
        let grouped = Set(folders.map(\.id))
        let loose = items.filter { $0.folderID.map { !grouped.contains($0) } ?? true }
        if !loose.isEmpty { result.append(Section(folder: nil, items: loose)) }
        return result
    }
}

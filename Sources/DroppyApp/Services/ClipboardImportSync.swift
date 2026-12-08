import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    /// Texts from another clipboard app's export: a JSON array of strings, or of
    /// objects carrying the text under a common key, or plain text with clips
    /// separated by blank lines. Empty entries are dropped; order is kept.
    nonisolated static func parseImport(_ data: Data) -> [String] {
        let keys = ["text", "string", "content", "value", "plainText", "body"]
        func texts(in json: Any) -> [String]? {
            if let strings = json as? [String] { return strings }
            if let objects = json as? [[String: Any]] {
                return objects.compactMap { object in keys.lazy.compactMap { object[$0] as? String }.first }
            }
            if let wrapper = json as? [String: Any] {
                for value in wrapper.values { if let found = texts(in: value), !found.isEmpty { return found } }
            }
            return nil
        }
        let raw: [String]
        if let json = try? JSONSerialization.jsonObject(with: data), let found = texts(in: json) {
            raw = found
        } else if let string = String(data: data, encoding: .utf8) {
            raw = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        } else {
            raw = []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Adds text clips behind the current history, skipping any already saved.
    /// The new batch is kept even when the history is at its limit: older
    /// unpinned clips make room for it. Returns how many were added.
    @discardableResult
    func importTexts(_ texts: [String], detail: String = "Imported", date: Date = Date()) -> Int {
        importClips(texts.map { text in
            let type: ClipboardItemType = text.contains("func ") || text.contains("import ") || text.contains("class ") ? .code : .all
            return ClipboardItem(type: type, text: text, detail: detail, date: date)
        })
    }

    /// The same import path, for importers that already built clips with a
    /// source app and detail. Deduplication, protection and saving stay here.
    @discardableResult
    func importClips(_ clips: [ClipboardItem]) -> Int {
        // Identity here must match `hasSameContent`: a path copied as text and
        // the file at that path are different clips. Deduping on `text` alone
        // let a file clip swallow an incoming text clip of the same string.
        func identity(_ item: ClipboardItem) -> String { "\(item.type.rawValue)\u{0}\(item.text)" }
        var known = Set(items.map(identity))
        var added = 0
        var addedIDs = Set<UUID>()
        for candidate in clips where !known.contains(identity(candidate)) {
            known.insert(identity(candidate))
            items.append(candidate)
            addedIDs.insert(candidate.id)
            added += 1
        }
        guard added > 0 else { return 0 }
        // The batch being imported is never evicted by its own arrival, neither
        // by the entry-count limit nor by the byte cap.
        trim(protecting: addedIDs)
        enforceSizeCap(protecting: addedIDs)
        saveItems()
        return added
    }
}

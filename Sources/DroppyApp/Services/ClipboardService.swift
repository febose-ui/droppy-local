import AppKit
import Foundation
import SwiftUI

public enum ClipboardItemType: String, Codable, CaseIterable {
    case all
    case images
    case files
    case code
}

public struct ClipboardItem: Identifiable, Codable, Equatable {
    public let id: UUID
    public let type: ClipboardItemType
    public let text: String
    public let detail: String?
    public let date: Date
    public var isStarred: Bool
    public var isPinned: Bool
    public var previewBase64: String?

    public var previewText: String { text }
    public var timeFormatted: String {
        date.formatted(date: .omitted, time: .shortened)
    }

    public init(
        id: UUID = UUID(),
        type: ClipboardItemType,
        text: String,
        detail: String? = nil,
        date: Date = Date(),
        isStarred: Bool = false,
        isPinned: Bool = false,
        previewBase64: String? = nil
    ) {
        self.id = id
        self.type = type
        self.text = text
        self.detail = detail
        self.date = date
        self.isStarred = isStarred
        self.isPinned = isPinned
        self.previewBase64 = previewBase64
    }
}

@MainActor
public final class ClipboardService: ObservableObject {
    public static let shared = ClipboardService()

    @Published public private(set) var items: [ClipboardItem] = []
    @Published public var searchQuery: String = ""
    @Published public var selectedFilter: ClipboardItemType = .all
    @Published public var isPaused: Bool = false

    private var lastChangeCount: Int = 0
    private var pollTimer: Timer?
    private let pasteboard = NSPasteboard.general
    private let defaults = UserDefaults.standard
    private let storageKey = "droppy.clipboard.v1"

    public init(startMonitoring: Bool = true) {
        loadItems()
        if items.isEmpty {
            seedInitialItems()
        }
        lastChangeCount = pasteboard.changeCount
        if startMonitoring {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkPasteboard() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
    }

    public var filteredItems: [ClipboardItem] {
        var result = items
        if selectedFilter != .all {
            result = result.filter { $0.type == selectedFilter }
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            result = result.filter { $0.text.lowercased().contains(q) || ($0.detail?.lowercased().contains(q) ?? false) }
        }
        return result
    }

    public func count(for type: ClipboardItemType) -> Int {
        if type == .all { return items.count }
        return items.filter { $0.type == type }.count
    }

    public func addItem(_ item: ClipboardItem) {
        items.insert(item, at: 0)
        saveItems()
    }

    public func toggleStar(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isStarred.toggle()
        saveItems()
    }

    public func togglePin(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPinned.toggle()
        saveItems()
    }

    public func removeItem(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        saveItems()
    }

    public func clearAll() {
        items.removeAll { $0.isPinned }
        saveItems()
    }

    public func copyToClipboard(_ item: ClipboardItem) {
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }

    private func checkPasteboard() {
        guard !isPaused else { return }
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        if let string = pasteboard.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existingIdx = items.firstIndex(where: { $0.text == trimmed }) {
                let existing = items.remove(at: existingIdx)
                items.insert(existing, at: 0)
            } else {
                let type: ClipboardItemType = trimmed.contains("func ") || trimmed.contains("import ") || trimmed.contains("class ") ? .code : .all
                let newItem = ClipboardItem(type: type, text: trimmed, detail: "Copied text")
                items.insert(newItem, at: 0)
                if items.count > 50 {
                    items = Array(items.prefix(50))
                }
            }
            saveItems()
        }
    }

    private func loadItems() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) else {
            return
        }
        self.items = decoded
    }

    private func saveItems() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func seedInitialItems() {
        items = [
            ClipboardItem(type: .code, text: "git checkout -b feature/droppy-island", detail: "Terminal command"),
            ClipboardItem(type: .all, text: "https://droppy.design/island-spec.pdf", detail: "Design link"),
            ClipboardItem(type: .all, text: "Physics Chapter 4: Electric Potential and Capacitance", detail: "Study notes")
        ]
        saveItems()
    }
}

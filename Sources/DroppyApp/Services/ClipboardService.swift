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

    deinit {
        pollTimer?.invalidate()
    }

    public var filteredItems: [ClipboardItem] {
        items.filter { item in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all: matchesFilter = true
            case .images: matchesFilter = item.type == .images
            case .files: matchesFilter = item.type == .files
            case .code: matchesFilter = item.type == .code
            }
            guard matchesFilter else { return false }
            if searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                return true
            }
            return item.text.localizedCaseInsensitiveContains(searchQuery) ||
                (item.detail?.localizedCaseInsensitiveContains(searchQuery) ?? false)
        }
    }

    public func count(for type: ClipboardItemType) -> Int {
        if type == .all { return items.count }
        return items.filter { $0.type == type }.count
    }

    public func copyToPasteboard(_ item: ClipboardItem) {
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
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

    public func deleteItem(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        saveItems()
    }

    public func clearAll() {
        items.removeAll { !$0.isPinned }
        saveItems()
    }

    private func checkPasteboard() {
        guard !isPaused else { return }
        let currentCount = pasteboard.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        if let string = pasteboard.string(forType: .string), !string.isEmpty {
            let isCode = string.contains("func ") || string.contains("import ") || string.contains("class ") || string.contains("const ") || string.contains("let ") || string.contains("{") && string.contains("}")
            let type: ClipboardItemType = isCode ? .code : .all
            addItem(ClipboardItem(type: type, text: string, detail: isCode ? "Swift / Script snippet" : "Text snippet"))
        } else if let image = NSImage(pasteboard: pasteboard) {
            addItem(ClipboardItem(type: .images, text: "Copied Image", detail: "\(Int(image.size.width))×\(Int(image.size.height)) px"))
        }
    }

    public func addItem(_ item: ClipboardItem) {
        if let idx = items.firstIndex(where: { $0.text == item.text }) {
            var existing = items.remove(at: idx)
            existing.isStarred = existing.isStarred || item.isStarred
            items.insert(existing, at: 0)
        } else {
            items.insert(item, at: 0)
        }
        if items.count > 50 {
            items = Array(items.prefix(50))
        }
        saveItems()
    }

    private func saveItems() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func loadItems() {
        guard let data = defaults.data(forKey: storageKey),
              let loaded = try? JSONDecoder().decode([ClipboardItem].self, from: data) else { return }
        self.items = loaded
    }

    private func seedInitialItems() {
        items = [
            ClipboardItem(type: .images, text: "Calendar Preview", detail: "Screenshot 2026-11-01 · 920×1080 px"),
            ClipboardItem(type: .images, text: "Timer Mockup", detail: "Screenshot 2026-11-01 · 920×1080 px"),
            ClipboardItem(type: .images, text: "Pomodoro Graph", detail: "Screenshot 2026-11-01 · 920×1080 px"),
            ClipboardItem(type: .images, text: "Agents Dashboard", detail: "Screenshot 2026-11-01 · 920×1080 px"),
            ClipboardItem(type: .code, text: "func islandClock(_ s: TimeInterval) -> String", detail: "Swift helper · DroppyApp"),
            ClipboardItem(type: .files, text: "Droppy.app", detail: "Application bundle · 18.4 MB"),
            ClipboardItem(type: .files, text: "Info.plist", detail: "Configuration file · 1.2 KB")
        ]
        saveItems()
    }
}

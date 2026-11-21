import AppKit
import Foundation

/// Runs the local tools against the app's own services. Everything is main
/// actor because the tray, clipboard and timer store are; the engine hops here
/// only after a read has been allowed or a write has been approved.
@MainActor
protocol MCPToolProviding: Sendable {
    func perform(name: String, arguments: [String: Any]) throws -> MCPToolResult
}

@MainActor
final class DefaultMCPToolProvider: MCPToolProviding {
    private let makeTray: @MainActor () -> ShelfTrayStore
    private let clipboard: @MainActor () -> ClipboardService
    private let timers: IntegrationTimerStore

    private static let iso = ISO8601DateFormatter()
    private static let listLimit = 25
    private static let clipLimit = 30
    private static let previewLimit = 200

    init(makeTray: @escaping @MainActor () -> ShelfTrayStore = { ShelfTrayStore(defaults: .droppy) },
         clipboard: @escaping @MainActor () -> ClipboardService = { ClipboardService.shared },
         timers: IntegrationTimerStore? = nil) {
        self.makeTray = makeTray
        self.clipboard = clipboard
        self.timers = timers ?? IntegrationTimerStore()
    }

    func perform(name: String, arguments: [String: Any]) throws -> MCPToolResult {
        switch name {
        case "tray.list":
            let items = makeTray().items.prefix(Self.listLimit).map { item -> [String: Any] in
                ["id": item.id.uuidString, "name": item.name, "path": item.path, "added": Self.iso.string(from: item.added)]
            }
            return .json(["items": items], summary: "\(items.count) tray file(s)")

        case "tray.add":
            let paths = try MCPArguments.paths("paths", in: arguments)
            let urls = paths.map { URL(fileURLWithPath: $0) }
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                return .failure("One or more files no longer exist.")
            }
            let tray = makeTray()
            let known = Set(tray.items.map(\.path))
            let fresh = urls.filter { !known.contains($0.path) }
            if !fresh.isEmpty { tray.add(fresh) }
            return .text("Added \(fresh.count) file(s) to the tray.")

        case "clipboard.list":
            let items = clipboard().items.prefix(Self.clipLimit).map { item -> [String: Any] in
                let preview = String(item.previewText.prefix(Self.previewLimit))
                return ["id": item.id.uuidString, "type": item.type.rawValue, "preview": preview,
                        "date": Self.iso.string(from: item.date)]
            }
            return .json(["items": items], summary: "\(items.count) clip(s)")

        case "clipboard.copy":
            let id = try MCPArguments.string("id", in: arguments, maxLength: 64)
            guard let uuid = UUID(uuidString: id), let item = clipboard().items.first(where: { $0.id == uuid }) else {
                return .failure("No clip has that id.")
            }
            clipboard().copyToClipboard(item)
            return .text("Clip copied to the pasteboard.")

        case "transform.ops":
            let ops: [[String: Any]] = QuickAction.allCases.map { ["id": $0.rawValue, "title": $0.title] }
            return .json(["operations": ops], summary: "\(ops.count) Transform operations")

        case "timer.start":
            let seconds = try MCPArguments.seconds(in: arguments)
            let label = try MCPArguments.optionalString("label", in: arguments)
            let id = timers.start(seconds: seconds, label: label)
            return .json(["id": id], summary: "Timer started.")

        case "timer.stop":
            let id = try MCPArguments.string("id", in: arguments, maxLength: 64)
            return timers.stop(id: id) ? .text("Timer stopped.") : .failure("No timer has that id.")

        case "timer.status":
            let snapshots = timers.status().map { entry -> [String: Any] in
                ["id": entry.id, "label": entry.label, "remaining": entry.remaining]
            }
            return .json(["timers": snapshots], summary: "\(snapshots.count) timer(s)")

        default:
            return .failure("Unknown tool: \(name)")
        }
    }
}

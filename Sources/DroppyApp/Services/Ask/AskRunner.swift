import AppKit
import Foundation

/// "✓ Saved note in Notes · Undo": what an approved action did, and how to take it back.
struct AskReceipt: Identifiable {
    let id = UUID()
    let action: AskAction
    let text: String
    let succeeded: Bool
    /// Read results go back to the planner.
    var readResult: String?
    var timerID: UUID?
    var undo: (@MainActor () -> Void)?
    var undone = false
}

/// Countdown timers started from Ask, shown in the receipts and the pill.
@MainActor
final class AskTimerCenter: ObservableObject {
    static let shared = AskTimerCenter()

    struct Timer: Identifiable, Equatable {
        let id: UUID
        let label: String
        let end: Date
    }

    @Published private(set) var timers: [Timer] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]

    @discardableResult
    func start(minutes: Double, label: String, now: Date = Date()) -> UUID {
        let id = UUID()
        let timer = Timer(id: id, label: label, end: now.addingTimeInterval(minutes * 60))
        timers.append(timer)
        tasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, timer.end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.finish(id)
        }
        return id
    }

    func cancel(_ id: UUID) {
        tasks.removeValue(forKey: id)?.cancel()
        timers.removeAll { $0.id == id }
    }

    private func finish(_ id: UUID) {
        guard let timer = timers.first(where: { $0.id == id }) else { return }
        timers.removeAll { $0.id == id }
        tasks[id] = nil
        NSSound(named: "Glass")?.play()
        LiveActivityCenter.shared.post("ask-timer-\(id)", symbol: "timer", tint: "#5EE6B8",
                                       title: "Timer done", detail: timer.label.isEmpty ? "Time's up" : timer.label, duration: 8)
    }

    /// "9:59" for the soonest timer.
    func remaining(_ timer: Timer, now: Date = Date()) -> String {
        islandClock(max(0, timer.end.timeIntervalSince(now)))
    }
}

/// Runs approved actions. Nothing here runs without an approval in `AskSession`.
@MainActor
struct AskRunner {
    var store: DroppyStore
    var approvedShortcuts: [String]
    var approvedScripts: [String: String]
    var pasteboard: NSPasteboard = .general
    var timers: AskTimerCenter = .shared
    var fetch: @Sendable (URL) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(from: $0) }

    func run(_ action: AskAction) async -> AskReceipt {
        let input = action.input
        switch action.kind {
        case .openURL:
            guard let url = safeURL(input["url"]) else { return failed(action, "Not a web link") }
            NSWorkspace.shared.open(url)
            return AskReceipt(action: action, text: "Opened \(AskAction.shortURL(url.absoluteString))", succeeded: true)

        case .readWebPage:
            guard let url = safeURL(input["url"]) else { return failed(action, "Not a web link") }
            return await read(url, action: action)

        case .readBrowserTab:
            guard let tab = Self.frontBrowserTab(), let url = safeURL(tab.url) else {
                return failed(action, "No browser tab in front")
            }
            var receipt = await read(url, action: action)
            receipt.readResult = "Title: \(tab.title)\nURL: \(tab.url)\n\n" + (receipt.readResult ?? "")
            return receipt

        case .findFiles:
            let query = input["query"] ?? ""
            let paths = Self.spotlight(query)
            return AskReceipt(action: action, text: "Found \(paths.count) file\(paths.count == 1 ? "" : "s") for \u{201C}\(query)\u{201D}",
                              succeeded: true, readResult: paths.isEmpty ? "No files found." : paths.joined(separator: "\n"))

        case .revealInFinder:
            let path = (input["path"] ?? "") as NSString
            guard FileManager.default.fileExists(atPath: path.expandingTildeInPath) else { return failed(action, "No such file") }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path.expandingTildeInPath)])
            return AskReceipt(action: action, text: "Showed \(path.lastPathComponent) in Finder", succeeded: true)

        case .moveToTrash:
            let url = URL(fileURLWithPath: ((input["path"] ?? "") as NSString).expandingTildeInPath)
            var trashed: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            } catch {
                return failed(action, "Couldn't move \(url.lastPathComponent) to the Trash")
            }
            let inTrash = trashed as URL?
            return AskReceipt(action: action, text: "Moved \(url.lastPathComponent) to the Trash", succeeded: true, undo: {
                if let inTrash { try? FileManager.default.moveItem(at: inTrash, to: url) }
            })

        case .saveNote:
            let text = (input["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return failed(action, "Empty note") }
            store.addNote(text: text)
            let id = store.notes.last?.id
            return AskReceipt(action: action, text: "Saved note in Notes", succeeded: true, undo: { [store] in
                store.notes.removeAll { $0.id == id }
            })

        case .copyToClipboard:
            let text = input["text"] ?? ""
            let previous = pasteboard.string(forType: .string)
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return AskReceipt(action: action, text: "Copied \(text.count) characters", succeeded: true, undo: { [pasteboard] in
                pasteboard.clearContents()
                if let previous { pasteboard.setString(previous, forType: .string) }
            })

        case .startTimer:
            guard let minutes = Double(input["minutes"] ?? ""), minutes > 0, minutes <= 24 * 60 else { return failed(action, "Not a timer length") }
            let id = timers.start(minutes: minutes, label: input["label"] ?? "")
            return AskReceipt(action: action, text: "Timer running", succeeded: true, timerID: id, undo: { [timers] in timers.cancel(id) })

        case .openApp:
            let name = input["name"] ?? ""
            guard let url = Self.application(named: name) else { return failed(action, "No app called \(name)") }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            return AskReceipt(action: action, text: "Opened \(url.deletingPathExtension().lastPathComponent)", succeeded: true)

        case .runShortcut:
            let name = input["name"] ?? ""
            guard approvedShortcuts.contains(name) else { return failed(action, "\u{201C}\(name)\u{201D} isn't an approved shortcut") }
            let code = await Self.run("/usr/bin/shortcuts", ["run", name])
            return AskReceipt(action: action, text: code == 0 ? "Ran shortcut \(name)" : "Shortcut \(name) failed (\(code))", succeeded: code == 0)

        case .runScript:
            let name = input["name"] ?? ""
            guard let path = approvedScripts[name] else { return failed(action, "\u{201C}\(name)\u{201D} isn't an approved script") }
            let code = await Self.run(path, [])
            return AskReceipt(action: action, text: code == 0 ? "Ran \(name)" : "\(name) failed (\(code))", succeeded: code == 0)
        }
    }

    private func failed(_ action: AskAction, _ text: String) -> AskReceipt {
        AskReceipt(action: action, text: text, succeeded: false, readResult: action.isRead ? "Failed: \(text)" : nil)
    }

    /// Web links only: no file:, javascript: or custom schemes.
    private func safeURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    private func read(_ url: URL, action: AskAction) async -> AskReceipt {
        do {
            let (data, response) = try await fetch(url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<400).contains(status) else { return failed(action, "\(AskAction.shortURL(url.absoluteString)) answered \(status)") }
            let text = Self.plainText(String(decoding: data.prefix(2_000_000), as: UTF8.self))
            return AskReceipt(action: action, text: "Read \(AskAction.shortURL(url.absoluteString))", succeeded: true,
                              readResult: String(text.prefix(20_000)))
        } catch {
            return failed(action, "Couldn't read \(AskAction.shortURL(url.absoluteString))")
        }
    }

    /// Visible text of an HTML page: scripts and styles out, tags out, entities decoded.
    static func plainText(_ html: String) -> String {
        var text = html
        for pattern in [#"(?is)<(script|style|noscript|svg)[^>]*>.*?</\1>"#, #"(?s)<!--.*?-->"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"(?i)<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        for (entity, value) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s*\n\s*"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The front tab of the frontmost supported browser, through Apple Events.
    static func frontBrowserTab() -> (url: String, title: String)? {
        let browsers: [(bundle: String, name: String, chromium: Bool)] = [
            ("com.apple.Safari", "Safari", false), ("com.google.Chrome", "Google Chrome", true),
            ("company.thebrowser.Browser", "Arc", true), ("com.brave.Browser", "Brave Browser", true),
        ]
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let ordered = browsers.sorted { ($0.bundle == front ? 0 : 1) < ($1.bundle == front ? 0 : 1) }.filter { running.contains($0.bundle) }
        for browser in ordered {
            let source = browser.chromium
                ? "tell application \"\(browser.name)\" to return (URL of active tab of front window) & \"\\n\" & (title of active tab of front window)"
                : "tell application \"Safari\" to return (URL of current tab of front window) & \"\\n\" & (name of current tab of front window)"
            var error: NSDictionary?
            if let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue {
                let parts = result.split(separator: "\n", maxSplits: 1).map(String.init)
                if let url = parts.first { return (url, parts.count > 1 ? parts[1] : "") }
            }
        }
        return nil
    }

    /// Spotlight, limited to the home folder, first 15 hits.
    static func spotlight(_ query: String) -> [String] {
        guard !query.isEmpty else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", NSHomeDirectory(), query]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(15).map(String.init)
    }

    static func application(named name: String) -> URL? {
        let clean = name.replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return nil }
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(clean + ".app")
            if FileManager.default.fileExists(atPath: url.path) { return url }
            if let match = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.first(where: { $0.lowercased() == clean.lowercased() + ".app" }) {
                return URL(fileURLWithPath: folder).appendingPathComponent(match)
            }
        }
        return nil
    }

    static func run(_ executable: String, _ arguments: [String]) async -> Int32 {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(returning: -1) }
        }
    }
}

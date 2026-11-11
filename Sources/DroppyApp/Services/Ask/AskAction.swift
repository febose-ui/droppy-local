import Foundation

/// One thing Ask can do on this Mac. Every action is shown to you first,
/// exactly, and runs only after you approve it.
struct AskAction: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case openURL = "open_url"
        case readWebPage = "read_web_page"
        case readBrowserTab = "read_browser_tab"
        case findFiles = "find_files"
        case revealInFinder = "reveal_in_finder"
        case moveToTrash = "move_to_trash"
        case saveNote = "save_note"
        case copyToClipboard = "copy_to_clipboard"
        case startTimer = "start_timer"
        case openApp = "open_app"
        case runShortcut = "run_shortcut"
        case runScript = "run_script"
    }

    let id: String
    let kind: Kind
    /// The tool input, as Claude (or the local parser) gave it.
    let input: [String: String]

    init(id: String = UUID().uuidString, kind: Kind, input: [String: String]) {
        self.id = id
        self.kind = kind
        self.input = input
    }

    /// "READ A PUBLIC WEB PAGE", as the card shows it.
    var title: String {
        switch kind {
        case .openURL: "Open a link"
        case .readWebPage: "Read a public web page"
        case .readBrowserTab: "Read the front browser tab"
        case .findFiles: "Find files"
        case .revealInFinder: "Show in Finder"
        case .moveToTrash: "Move to Trash"
        case .saveNote: "Save a note"
        case .copyToClipboard: "Copy to the clipboard"
        case .startTimer: "Start a timer"
        case .openApp: "Open an app"
        case .runShortcut: "Run a shortcut"
        case .runScript: "Run a script"
        }
    }

    /// The exact thing it will touch: the URL, the note text, "10 minutes · Review the PR".
    var detail: String {
        switch kind {
        case .openURL, .readWebPage: Self.shortURL(input["url"] ?? "")
        case .readBrowserTab: "Safari, Chrome, Arc or Brave, whichever is in front"
        case .findFiles: "\u{201C}\(input["query"] ?? "")\u{201D} in your home folder"
        case .revealInFinder, .moveToTrash: (input["path"] ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
        case .saveNote: input["text"] ?? ""
        case .copyToClipboard: input["text"] ?? ""
        case .startTimer:
            [Self.minutesText(input["minutes"]), input["label"]].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " \u{00B7} ")
        case .openApp: input["name"] ?? ""
        case .runShortcut, .runScript: input["name"] ?? ""
        }
    }

    /// Reads something and hands it back to the planner; changes nothing.
    var isRead: Bool { [.readWebPage, .readBrowserTab, .findFiles].contains(kind) }

    static func shortURL(_ raw: String) -> String {
        guard let url = URL(string: raw), let host = url.host else { return raw }
        let path = url.path == "/" ? "" : url.path
        return host.replacingOccurrences(of: "www.", with: "") + path
    }

    static func minutesText(_ raw: String?) -> String? {
        guard let raw, let minutes = Double(raw) else { return nil }
        if minutes < 1 { return "\(Int(minutes * 60)) seconds" }
        let whole = Int(minutes.rounded())
        return whole == 1 ? "1 minute" : "\(whole) minutes"
    }

    // MARK: Tools for Claude

    private struct Field { let name: String; let type: String; let help: String }

    private static let fields: [Kind: (help: String, fields: [Field])] = [
        .openURL: ("Open a web link in the default browser.", [Field(name: "url", type: "string", help: "Full https URL")]),
        .readWebPage: ("Read the text of a public web page so you can use it in a next step.", [Field(name: "url", type: "string", help: "Full https URL")]),
        .readBrowserTab: ("Read the URL, title and text of the browser tab in front (\"that page\", \"this tab\").", []),
        .findFiles: ("Search the user's files by name or content with Spotlight. Returns paths.", [Field(name: "query", type: "string", help: "What to search for")]),
        .revealInFinder: ("Show a file or folder in Finder.", [Field(name: "path", type: "string", help: "Absolute path")]),
        .moveToTrash: ("Move a file to the Trash (can be undone).", [Field(name: "path", type: "string", help: "Absolute path")]),
        .saveNote: ("Save a note in Droppy Notes.", [Field(name: "text", type: "string", help: "The note, written out in full")]),
        .copyToClipboard: ("Put text on the clipboard.", [Field(name: "text", type: "string", help: "Exact text")]),
        .startTimer: ("Start a countdown timer in the notch.", [Field(name: "minutes", type: "number", help: "Length in minutes"),
                                                             Field(name: "label", type: "string", help: "What it's for, short")]),
        .openApp: ("Open an app by name.", [Field(name: "name", type: "string", help: "App name, e.g. Safari")]),
        .runShortcut: ("Run one of the user's approved Shortcuts by exact name.", [Field(name: "name", type: "string", help: "Shortcut name")]),
        .runScript: ("Run one of the user's approved scripts by exact name.", [Field(name: "name", type: "string", help: "Script name")]),
    ]

    /// Messages API tool definitions, strict so inputs always match.
    static func toolDefinitions(shortcuts: [String], scripts: [String]) -> [[String: Any]] {
        Kind.allCases.compactMap { kind -> [String: Any]? in
            if kind == .runShortcut, shortcuts.isEmpty { return nil }
            if kind == .runScript, scripts.isEmpty { return nil }
            guard let spec = fields[kind] else { return nil }
            var properties: [String: Any] = [:]
            for field in spec.fields {
                var property: [String: Any] = ["type": field.type, "description": field.help]
                if kind == .runShortcut, field.name == "name" { property["enum"] = shortcuts }
                if kind == .runScript, field.name == "name" { property["enum"] = scripts }
                properties[field.name] = property
            }
            return [
                "name": kind.rawValue,
                "description": spec.help,
                "strict": true,
                "input_schema": ["type": "object", "properties": properties,
                                 "required": spec.fields.map(\.name), "additionalProperties": false] as [String: Any],
            ]
        }
    }

    /// From a `tool_use` block. Numbers become strings; unknown tools are dropped.
    static func from(toolUse block: [String: Any]) -> AskAction? {
        guard let name = block["name"] as? String, let kind = Kind(rawValue: name) else { return nil }
        let raw = block["input"] as? [String: Any] ?? [:]
        var input: [String: String] = [:]
        for (key, value) in raw {
            if let text = value as? String { input[key] = text }
            else if let number = value as? NSNumber { input[key] = number.stringValue }
        }
        return AskAction(id: block["id"] as? String ?? UUID().uuidString, kind: kind, input: input)
    }
}

/// Direct commands that work with no AI at all: "open github.com",
/// "timer 10m review the PR", "note buy milk", "copy hello", "find invoice".
enum AskCommandParser {
    static func parse(_ text: String) -> [AskAction]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        func rest(after prefixes: [String]) -> String? {
            for prefix in prefixes where lower.hasPrefix(prefix + " ") {
                return String(trimmed.dropFirst(prefix.count + 1)).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
        if let body = rest(after: ["timer", "set a timer for", "start a timer for", "set timer"]) {
            let parts = body.split(separator: " ", maxSplits: 1).map(String.init)
            guard let first = parts.first, let minutes = minutes(first) else { return nil }
            var label = parts.count > 1 ? parts[1] : ""
            for filler in ["minutes ", "minute ", "mins ", "min "] where label.lowercased().hasPrefix(filler) { label = String(label.dropFirst(filler.count)) }
            if label.lowercased().hasPrefix("to ") || label.lowercased().hasPrefix("for ") { label = String(label.drop { $0 != " " }.dropFirst()) }
            return [AskAction(kind: .startTimer, input: ["minutes": String(minutes), "label": label])]
        }
        if let body = rest(after: ["note", "save a note", "save note", "remember"]) {
            return [AskAction(kind: .saveNote, input: ["text": body])]
        }
        if let body = rest(after: ["copy"]) { return [AskAction(kind: .copyToClipboard, input: ["text": body])] }
        if let body = rest(after: ["find", "search for"]) { return [AskAction(kind: .findFiles, input: ["query": body])] }
        if let body = rest(after: ["read"]), let url = url(body) { return [AskAction(kind: .readWebPage, input: ["url": url])] }
        if lower == "read this tab" || lower == "read this page" || lower == "read the tab" { return [AskAction(kind: .readBrowserTab, input: [:])] }
        if let body = rest(after: ["open", "go to", "launch"]) {
            if let url = url(body) { return [AskAction(kind: .openURL, input: ["url": url])] }
            return [AskAction(kind: .openApp, input: ["name": body])]
        }
        return nil
    }

    /// "10", "10m", "90s", "1h" → minutes.
    static func minutes(_ token: String) -> Double? {
        let lower = token.lowercased()
        if let value = Double(lower) { return value }
        if lower.hasSuffix("m"), let value = Double(lower.dropLast()) { return value }
        if lower.hasSuffix("min"), let value = Double(lower.dropLast(3)) { return value }
        if lower.hasSuffix("s"), let value = Double(lower.dropLast()) { return value / 60 }
        if lower.hasSuffix("h"), let value = Double(lower.dropLast()) { return value * 60 }
        return nil
    }

    /// "github.com/x" → "https://github.com/x"; app names aren't URLs.
    static func url(_ text: String) -> String? {
        let candidate = text.trimmingCharacters(in: .whitespaces)
        guard !candidate.contains(" ") else { return nil }
        if candidate.hasPrefix("http://") || candidate.hasPrefix("https://") { return candidate }
        guard candidate.contains("."), let last = candidate.split(separator: ".").last, last.count >= 2, last.allSatisfy(\.isLetter) || candidate.contains("/") else { return nil }
        return "https://" + candidate
    }
}

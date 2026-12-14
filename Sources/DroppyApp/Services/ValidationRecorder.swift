import Foundation

/// Explicitly opt-in local diagnostic events. No clipboard text, file names,
/// prompts or credentials are recorded; normal launches perform no file IO.
enum ValidationRecorder {
    private static let queue = DispatchQueue(label: "droppy.validation", qos: .utility)

    /// The two stop signals for the open-latency probe. `islandOpenedEvent` is
    /// recorded at the end of `NotchPanel.setExpanded(true)`; `islandOpenCommittedEvent`
    /// is recorded just after the main run loop commits the open's first Core
    /// Animation transaction (SwiftUI layout included). Both are opt-in (see `isEnabled`).
    static let islandOpenedEvent = "island-opened"
    static let islandOpenCommittedEvent = "island-open-committed"
    static let islandCloseStartedEvent = "island-close-started"
    static let islandCloseCommittedEvent = "island-close-committed"
    static let openTriggerEvent = "open-trigger"
    static let pageSwitchTriggerEvent = "page-switch-trigger"
    static let pageSwitchCommittedEvent = "page-switch-committed"

    private static let logBase: String? = {
        guard let base = ProcessInfo.processInfo.environment["DROPPY_VALIDATION_LOG"], !base.isEmpty else { return nil }
        return base
    }()

    /// True only when an opt-in validation log is configured. Callers can gate
    /// even the cost of *scheduling* follow-up work on this; `event` still
    /// no-ops on its own, so ordinary launches perform no extra work at all.
    static var isEnabled: Bool { logBase != nil }

    static func event(_ name: String, fields: [String: String] = [:]) {
        guard let base = logBase else { return }
        append(name, fields: fields, to: URL(fileURLWithPath: base + ".events.jsonl"))
    }

    /// Fields carried by both open stop signals, so each can be attributed to
    /// the same display. Pure, so the event shape is covered by a unit test.
    static func islandOpenFields(display: UInt32) -> [String: String] {
        ["display": String(display)]
    }

    /// Convenience so the call site keeps the same timestamp semantics: `event`
    /// captures `Date()` synchronously, then writes on the utility queue.
    static func islandOpened(display: UInt32) {
        event(islandOpenedEvent, fields: islandOpenFields(display: display))
    }

    static func islandOpenCommitted(display: UInt32) {
        event(islandOpenCommittedEvent, fields: islandOpenFields(display: display))
    }

    static func islandCloseStarted(display: UInt32) {
        event(islandCloseStartedEvent, fields: islandOpenFields(display: display))
    }

    static func islandCloseCommitted(display: UInt32) {
        event(islandCloseCommittedEvent, fields: islandOpenFields(display: display))
    }

    /// Fields attached to one open-latency probe trigger. Kept as a pure helper
    /// so the event shape is covered by a test without posting a real notification.
    static func openTriggerFields(sequence: Int) -> [String: String] {
        ["sequence": String(sequence), "source": "probe"]
    }

    /// Marks the instant the debug open trigger was received, before the hotkey
    /// callback runs. The parser pairs this with the following `island-opened`.
    static func openTrigger(sequence: Int) {
        event(openTriggerEvent, fields: openTriggerFields(sequence: sequence))
    }

    /// Fields attached to one isolated page-switch probe trigger. The target is
    /// a tab raw value from a fixed allowlist, never free text or a path.
    static func pageSwitchTriggerFields(sequence: Int, target: String) -> [String: String] {
        ["sequence": String(sequence), "source": "probe", "target": target]
    }

    static func pageSwitchCommittedFields(tab: String) -> [String: String] {
        ["tab": tab]
    }

    /// Marks the instant a scripted page destination was received. The parser
    /// pairs it with the next committed frame after the tab body changes.
    static func pageSwitchTrigger(sequence: Int, target: String) {
        event(pageSwitchTriggerEvent, fields: pageSwitchTriggerFields(sequence: sequence, target: target))
    }

    static func pageSwitchCommitted(tab: String) {
        event(pageSwitchCommittedEvent, fields: pageSwitchCommittedFields(tab: tab))
    }

    static func append(_ name: String, fields: [String: String], to url: URL) {
        let time = Date().timeIntervalSince1970
        queue.async {
            let record: [String: Any] = ["event": name, "time": time, "fields": fields]
            guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
            data.append(10)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            do { try handle.seekToEnd(); try handle.write(contentsOf: data) } catch { }
        }
    }

    static func flush() { queue.sync {} }
}

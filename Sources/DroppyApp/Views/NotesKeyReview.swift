import AppKit
import SwiftUI

/// Drives the Notes page with key events sent straight to an offscreen window
/// of its own (never the system's input), then prints what happened to the
/// notes as JSON lines: `DROPPY_NOTES_KEYS_REVIEW=1 .build/release/DroppyApp`.
/// Uses a throwaway preferences domain and no database.
@MainActor
enum NotesKeyReview {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    static func runIfRequested() -> Bool {
        guard ProcessInfo.processInfo.environment["DROPPY_NOTES_KEYS_REVIEW"] != nil else { return false }
        NSApplication.shared.setActivationPolicy(.accessory)
        let domain = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyNotesKeyReview-\(UUID().uuidString)").path
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(atPath: domain + ".plist") }
        let store = DroppyStore(defaults: defaults)
        let island = IslandState()
        let size = NSSize(width: ShelfMetrics.schoolWidth, height: 420)
        let host = NSHostingView(rootView: IslandNotesView(store: store, island: island)
            .frame(width: size.width, height: size.height).background(Color.black).preferredColorScheme(.dark))
        let window = KeyWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        window.makeKey()
        settle()

        let script = Script(window: window, store: store)
        for step in steps { step(script) }
        window.orderOut(nil)
        return true
    }

    /// Each check prints one line: what it did and whether the notes came out as expected.
    private static let steps: [(Script) -> Void] = [
        { s in
            s.focusComposer()
            s.type("call mum tomorrow 5pm")
            s.key(.return)
            let note = s.store.notes.last
            let due = note?.dueAt.map { NoteDue.label(due: $0, hasTime: note?.dueHasTime ?? true) }
            s.report("date phrase becomes a due date", note?.text == "call mum" && due == "Tomorrow 17:00",
                     "\(note?.text ?? "-") / \(due ?? "no date")")
        },
        { s in
            s.type("pick up parcel fri")
            s.key(.delete)
            s.key(.return)
            let note = s.store.notes.last
            s.report("Backspace turns the date down", note?.text == "pick up parcel fri" && note?.dueAt == nil,
                     "\(note?.text ?? "-") / \(note?.dueAt == nil ? "no date" : "dated")")
            s.report("add field keeps focus after Return", s.store.notes.count == 2, "\(s.store.notes.count) notes")
        },
    ]

    @MainActor
    final class Script {
        let window: NSWindow
        let store: DroppyStore

        init(window: NSWindow, store: DroppyStore) {
            self.window = window
            self.store = store
        }

        enum Key {
            case `return`, delete, escape, space, up, down
            case char(String)
            var code: UInt16 {
                switch self {
                case .return: 36
                case .delete: 51
                case .escape: 53
                case .space: 49
                case .up: 126
                case .down: 125
                case .char: 0
                }
            }
            var characters: String {
                switch self {
                case .return: "\r"
                case .delete: "\u{7F}"
                case .escape: "\u{1B}"
                case .space: " "
                case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
                case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
                case .char(let c): c
                }
            }
        }

        func focusComposer() {
            if let field = Self.textFields(in: window.contentView).first { window.makeFirstResponder(field) }
            NotesKeyReview.settle()
        }

        func type(_ text: String) {
            for character in text { key(.char(String(character))) }
        }

        func key(_ key: Key, modifiers: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: key.characters,
                                                   charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code) else { continue }
                // As NSApplication does: key equivalents first, then the responder chain.
                if type == .keyDown, !modifiers.intersection([.command, .control]).isEmpty, window.performKeyEquivalent(with: event) { continue }
                window.sendEvent(event)
            }
            NotesKeyReview.settle()
        }

        func report(_ check: String, _ passed: Bool, _ detail: String) {
            let line: [String: Any] = ["check": check, "pass": passed, "detail": detail]
            if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) {
                print(String(decoding: data, as: UTF8.self))
            }
        }

        static func textFields(in view: NSView?) -> [NSTextField] {
            guard let view else { return [] }
            return (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { textFields(in: $0) }
        }
    }

    /// Lets SwiftUI apply state and focus changes.
    static func settle(_ seconds: TimeInterval = 0.12) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}

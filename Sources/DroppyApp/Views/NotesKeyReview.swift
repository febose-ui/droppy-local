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

        let script = Script(window: window, store: store, island: island)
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
        { s in
            // Step 5: Esc leaves the add field for the list; arrows, Space, S, ⌘⌫ and ⌘Z act on the selected row.
            s.store.notes = [IslandNote(text: "Alpha", isImportant: true, sortIndex: 0), IslandNote(text: "Bravo", sortIndex: 1),
                             IslandNote(text: "Charlie", sortIndex: 2)]
            s.settle()
            s.focusComposer()
            s.key(.escape)
            s.key(.down)
            s.key(.space)
            s.report("Esc, ↓, Space ticks the second row", s.note("Bravo")?.isCompleted == true && s.note("Alpha")?.isCompleted == false,
                     s.summary())
            s.key(.char("s"))
            s.report("S stars the selected row", s.note("Bravo")?.isImportant == true, s.summary())
            s.key(.up)
            s.key(.delete, modifiers: .command)
            s.report("↑ then ⌘⌫ deletes that row", s.note("Charlie") == nil && s.store.notes.count == 2, s.summary())
            s.key(.char("z"), modifiers: .command)
            s.report("⌘Z brings it back", s.note("Charlie") != nil && s.store.notes.count == 3, s.summary())
        },
        { s in
            // Step 4: Return opens the selected note; typing edits it; Esc closes and saves.
            s.key(.up)
            s.key(.up)
            s.key(.return)
            s.key(.char("a"), modifiers: .command)
            s.type("Alpha renamed")
            s.key(.escape)
            s.report("Return opens, typing renames, Esc closes", s.note("Alpha renamed") != nil, s.summary())
            s.key(.return)
            s.key(.char("a"), modifiers: .command)
            s.key(.delete)
            s.key(.escape)
            s.report("clearing the title asks instead of saving", s.note("Alpha renamed") != nil && s.store.notes.count == 3, s.summary())
            s.type("Alpha again")
            s.key(.escape)
            s.report("typing a title again closes it", s.note("Alpha again") != nil, s.summary())
        },
        { s in
            s.key(.char("n"), modifiers: .command)
            s.type("First quick one")
            s.key(.return)
            s.type("Second quick one")
            s.key(.return)
            s.report("⌘N then two notes in a row", s.note("First quick one") != nil && s.note("Second quick one") != nil, s.summary())
            s.key(.down)
            s.key(.space)
            s.report("↓ from the add field goes to the list", s.store.notes.contains { $0.isCompleted && $0.text != "Bravo" }, s.summary())
        },
        { s in
            // Step 6: the "New note" shortcut lands in the add field even from the list.
            s.island.composeNote = true
            s.settle()
            s.type("From the shortcut")
            s.key(.return)
            s.report("New note shortcut focuses the add field", s.note("From the shortcut") != nil && !s.island.composeNote, s.summary())
        },
        { s in
            // Step 8: with 8+ notes, ⌘F searches; Return goes to the first match; Space ticks it.
            s.store.notes = (1...9).map { IslandNote(text: "Filler \($0)", sortIndex: Double($0)) }
                + [IslandNote(text: "Feed the zebra #zoo", sortIndex: 20)]
            s.settle()
            s.key(.char("f"), modifiers: .command)
            s.type("zebra")
            s.key(.return)
            s.key(.space)
            s.report("⌘F, type, Return, Space ticks the match", s.store.notes.first { $0.text.contains("zebra") }?.isCompleted == true
                     && s.store.notes.filter(\.isCompleted).count == 1, s.summary())
        },
    ]

    @MainActor
    final class Script {
        let window: NSWindow
        let store: DroppyStore
        let island: IslandState

        init(window: NSWindow, store: DroppyStore, island: IslandState) {
            self.window = window
            self.store = store
            self.island = island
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
                if type == .keyDown, !modifiers.intersection([.command, .control]).isEmpty, window.performKeyEquivalent(with: event) {
                    if ProcessInfo.processInfo.environment["DROPPY_NOTES_KEYS_TRACE"] != nil { print("trace: key equivalent took \(key.characters.debugDescription)") }
                    continue
                }
                window.sendEvent(event)
            }
            NotesKeyReview.settle()
        }

        func note(_ text: String) -> IslandNote? { store.notes.first { $0.text == text } }

        func summary() -> String {
            store.notes.map { "\($0.text)\($0.isCompleted ? " ✓" : "")\($0.isImportant ? " ★" : "")" }.joined(separator: ", ")
        }

        func settle() { NotesKeyReview.settle() }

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

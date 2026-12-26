import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Registers the shortcuts the Settings window has chosen.
@MainActor
final class ShortcutCenter: ObservableObject {
    static let shared = ShortcutCenter()
    static let none = "none"

    @Published private(set) var combos: [ShortcutAction: KeyCombo] = [:]
    /// Shortcuts macOS refused, usually because another app owns them.
    @Published private(set) var refused: Set<ShortcutAction> = []

    var perform: (ShortcutAction) -> Void = { _ in }

    private let hotKeys = HotKeyCenter()
    private let defaults: UserDefaults
    private var isSuspended = false

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        combos = Self.load(from: defaults)
    }

    static func load(from defaults: UserDefaults) -> [ShortcutAction: KeyCombo] {
        var result: [ShortcutAction: KeyCombo] = [:]
        for action in ShortcutAction.allCases {
            let stored = defaults.string(forKey: action.storageKey)
            let combo: KeyCombo? = if let stored { KeyCombo(stored: stored) } else { action.defaultCombo }
            if let combo { result[action] = combo }
        }
        return result
    }

    /// Clearing keeps "none" so a default doesn't come back.
    func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        if let combo {
            for (other, existing) in combos where existing == combo && other != action {
                defaults.set(Self.none, forKey: other.storageKey)
            }
        }
        defaults.set(combo?.stored ?? Self.none, forKey: action.storageKey)
        combos = Self.load(from: defaults)
        registerAll()
    }

    /// The recorder needs the keys for itself.
    func suspend() {
        isSuspended = true
        hotKeys.unregisterAll()
    }

    func resume() {
        isSuspended = false
        registerAll()
    }

    /// For changes made elsewhere: import, hard reset.
    func reloadIfChanged() {
        let latest = Self.load(from: defaults)
        guard latest != combos else { return }
        combos = latest
        registerAll()
    }

    func registerAll() {
        guard !AppRuntime.isIsolated else { return }
        guard !isSuspended else { return }
        hotKeys.unregisterAll()
        var failed: Set<ShortcutAction> = []
        for (action, combo) in combos {
            let ok = hotKeys.register(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] in
                self?.perform(action)
            }
            if !ok { failed.insert(action) }
        }
        refused = failed
    }

    func stop() {
        hotKeys.unregisterAll()
    }

    /// Clipboard's row: the main shortcut, then how many more are set.
    func summary(for group: ShortcutGroup) -> String? {
        let set = group.actions.compactMap { action in combos[action].map { (action, $0) } }
        guard let first = set.first else { return nil }
        return set.count > 1 ? "\(first.1.display)  +\(set.count - 1)" : first.1.display
    }

    /// macOS behaviours the action's combo collides with even though Carbon
    /// would register it — proactive, shown before any refusal. The sheet
    /// renders these next to the recorder.
    func advisories(for action: ShortcutAction) -> [HotKeyAdvisory] {
        combos[action].map { HotKeyAdvisor.advisories(for: $0) } ?? []
    }

    /// Plain-English reason a shortcut was refused, naming the known rival
    /// (Spotlight, input sources, the non-breaking space) when there is one.
    /// Nil while the action's combo is registered or unset.
    func conflictNote(for action: ShortcutAction) -> String? {
        guard refused.contains(action), let combo = combos[action] else { return nil }
        return HotKeyAdvisor.refusalNote(for: combo)
    }

    /// The subtitle of a row in the all-shortcuts list. A refused combo says
    /// why it was refused; a combo Carbon accepted but that collides with a
    /// macOS behaviour still gets a plain warning. Both are computed from
    /// state, so the list and the registered keys cannot silently disagree.
    static func rowSubtitle(for action: ShortcutAction,
                            combos: [ShortcutAction: KeyCombo],
                            refused: Set<ShortcutAction>) -> String {
        if refused.contains(action), let combo = combos[action] {
            return HotKeyAdvisor.refusalNote(for: combo)
        }
        if let combo = combos[action], let advisory = HotKeyAdvisor.advisories(for: combo).first {
            return "\(action.group.title) · \(advisory.message)"
        }
        return action.group.title
    }
}

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key plus Carbon modifiers, stored as "keyCode:modifiers".
struct KeyCombo: Equatable {
    var keyCode: Int
    var modifiers: Int

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(stored: String) {
        let parts = stored.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let keyCode = Int(parts[0]), let modifiers = Int(parts[1]),
              (0...127).contains(keyCode), UInt32(exactly: modifiers) != nil else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// What the recorder keeps. A bare letter would stop that letter working
    /// everywhere, so it needs ⌘, ⌃ or ⌥; function keys don't.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        let code = Int(event.keyCode)
        guard modifiers & (cmdKey | optionKey | controlKey) != 0 || Self.functionKeys[code] != nil else { return nil }
        self.init(keyCode: code, modifiers: modifiers)
    }

    var stored: String { "\(keyCode):\(modifiers)" }

    var display: String {
        var parts: [String] = []
        if modifiers & controlKey != 0 { parts.append("⌃") }
        if modifiers & optionKey != 0 { parts.append("⌥") }
        if modifiers & shiftKey != 0 { parts.append("⇧") }
        if modifiers & cmdKey != 0 { parts.append("⌘") }
        parts.append(Self.keyName(keyCode))
        return parts.joined(separator: " ")
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private static let namedKeys: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    ]

    private static let letters: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]

    private static func keyName(_ code: Int) -> String {
        // "Space" is the one key name that lands inside sentences (conflict
        // notes, summaries), so it resolves through L10n at display time;
        // the rest are locale-free glyphs.
        if code == kVK_Space { return L10n.s("Space") }
        return functionKeys[code] ?? namedKeys[code] ?? letters[code] ?? "Key \(code)"
    }
}

/// The groups the Settings window's "Set up" buttons open.
enum ShortcutGroup: String, Identifiable {
    case shelf, basket, multiBasket, clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: L10n.s("Shelf shortcuts")
        case .basket: L10n.s("Basket shortcuts")
        case .multiBasket: L10n.s("Multi-Basket shortcuts")
        case .clipboard: L10n.s("Clipboard shortcuts")
        }
    }

    var actions: [ShortcutAction] { ShortcutAction.allCases.filter { $0.group == self } }
}

enum ShortcutAction: String, CaseIterable, Identifiable {
    case toggleIsland, shelfNowPlaying, floatingPlayer, lockNowPlaying
    case callBasket, closeBaskets
    case newBasket, gatherBaskets
    case openClipboard, pauseClipboard, clearClipboard
    case newNote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleIsland: L10n.s("Open or close the notch")
        case .shelfNowPlaying: L10n.s("Open Now Playing")
        case .floatingPlayer: L10n.s("Floating player")
        case .lockNowPlaying: L10n.s("Now Playing lock view")
        case .callBasket: L10n.s("Call the basket")
        case .closeBaskets: L10n.s("Put baskets away")
        case .newBasket: L10n.s("New basket")
        case .gatherBaskets: L10n.s("Bring baskets to the pointer")
        case .openClipboard: L10n.s("Open history")
        case .pauseClipboard: L10n.s("Pause or resume recording")
        case .clearClipboard: L10n.s("Clear history, except pinned")
        case .newNote: L10n.s("New note in the notch")
        }
    }

    var group: ShortcutGroup {
        switch self {
        case .toggleIsland, .shelfNowPlaying, .floatingPlayer, .lockNowPlaying, .newNote: .shelf
        case .callBasket, .closeBaskets: .basket
        case .newBasket, .gatherBaskets: .multiBasket
        case .openClipboard, .pauseClipboard, .clearClipboard: .clipboard
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .toggleIsland: KeyCombo(keyCode: kVK_ANSI_D, modifiers: cmdKey | optionKey | controlKey)
        case .floatingPlayer: KeyCombo(keyCode: kVK_ANSI_P, modifiers: cmdKey | optionKey | controlKey)
        case .lockNowPlaying: KeyCombo(keyCode: kVK_ANSI_L, modifiers: cmdKey | optionKey | controlKey)
        case .openClipboard: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey | optionKey | controlKey)
        default: nil
        }
    }

    var storageKey: String { "settings.shortcut.\(rawValue)" }
}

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
            let combo = stored == nil ? action.defaultCombo : KeyCombo(stored: stored!)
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

struct ShortcutsSheet: View {
    let group: ShortcutGroup
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(group.title).font(.system(size: 15, weight: .semibold))
            VStack(spacing: 8) {
                ForEach(group.actions) { action in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(action.title).font(.system(size: 13))
                            // A refused registration names its rival; a clean
                            // but colliding combo still earns a quiet warning.
                            if let note = center.conflictNote(for: action) {
                                Text(note)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(hex: "#FF9F0A"))
                            } else if let advisory = center.advisories(for: action).first {
                                Text(advisory.message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        ShortcutField(target: .action(action))
                    }
                }
            }
            HStack {
                Text(L10n.s("Click a shortcut, then press the keys. Delete clears it, Esc cancels."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.s("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .id(l10n.revision)
    }
}

/// One recorder for both the built-in shortcuts and Pulse's own hotkey. The
/// mechanics are identical; only the target differs.
enum ShortcutRecorderTarget {
    case action(ShortcutAction)
    case launcher
}

@MainActor
struct ShortcutField: View {
    let target: ShortcutRecorderTarget
    @ObservedObject private var center: ShortcutCenter
    @ObservedObject private var launcher: LauncherCenter
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var isRecording = false
    @State private var monitor: Any?

    init(target: ShortcutRecorderTarget,
         center: ShortcutCenter? = nil,
         launcher: LauncherCenter? = nil) {
        self.target = target
        _center = ObservedObject(wrappedValue: center ?? .shared)
        _launcher = ObservedObject(wrappedValue: launcher ?? .shared)
    }

    private var combo: KeyCombo? {
        switch target {
        case .action(let action): return center.combos[action]
        case .launcher: return launcher.hotkey
        }
    }

    private var targetTitle: String {
        switch target {
        case .action(let action): return action.title
        case .launcher: return L10n.s("Pulse launcher")
        }
    }

    private var statusNote: String? {
        guard case .action(let action) = target else { return nil }
        return center.conflictNote(for: action) ?? center.advisories(for: action).first?.message
    }

    private var instructions: String {
        L10n.s("Click, then press the new key combination. While recording, Delete clears it and Escape cancels.")
    }

    private var helpText: String {
        if let combo {
            return L10n.f("Shortcut %@. Click to change it.", combo.display)
        }
        return L10n.s("No shortcut assigned. Click, then press the keys.")
    }

    static func accessibilityValue(isRecording: Bool, combo: KeyCombo?) -> String {
        if isRecording { return L10n.s("Recording") }
        return combo?.display ?? L10n.s("No shortcut assigned")
    }

    private var accessibilityHint: String {
        guard let statusNote else { return instructions }
        return L10n.f("%@ %@", statusNote, instructions)
    }

    private var controlFill: Color {
        switch (colorScheme, isRecording) {
        case (.dark, true): return .white.opacity(0.16)
        case (.dark, false): return .white.opacity(0.08)
        case (_, true): return .black.opacity(0.12)
        case (_, false): return .black.opacity(0.055)
        }
    }

    private var controlStroke: Color {
        if isRecording { return DroppyUI.accent }
        return colorScheme == .dark ? .white.opacity(0.07) : .black.opacity(0.1)
    }

    var body: some View {
        Button(action: toggleRecording) {
            Text(isRecording ? L10n.s("Press keys…") : combo?.display ?? L10n.s("Record"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isRecording ? DroppyUI.accent : combo == nil ? .secondary : .primary)
                .lineLimit(1)
                .frame(minWidth: 104)
                .frame(height: 26)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(controlStroke, lineWidth: isRecording ? 1.5 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.f("Shortcut for %@", targetTitle))
        .accessibilityValue(Self.accessibilityValue(isRecording: isRecording, combo: combo))
        .accessibilityHint(accessibilityHint)
        .help(helpText)
        .onDisappear(perform: stop)
        .id(l10n.revision)
    }

    private func toggleRecording() {
        isRecording ? stop() : start()
    }

    private func start() {
        switch target {
        case .action: center.suspend()
        case .launcher: launcher.suspendHotkey()
        }
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape:
                stop()
            case kVK_Delete, kVK_ForwardDelete:
                switch target {
                case .action(let action): center.set(nil, for: action)
                // Delete restores the current default, not a hardcoded combo.
                case .launcher: launcher.setHotkey(LauncherCenter.defaultHotkey)
                }
                stop()
            default:
                guard let captured = KeyCombo(event: event) else { return nil }
                switch target {
                case .action(let action): center.set(captured, for: action)
                case .launcher: launcher.setHotkey(captured)
                }
                stop()
            }
            return nil
        }
    }

    private func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        switch target {
        case .action: center.resume()
        case .launcher: launcher.resumeHotkey()
        }
    }
}

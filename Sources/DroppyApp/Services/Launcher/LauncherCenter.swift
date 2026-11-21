import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI

/// Raw preference keys live here, not in SettingsModel: Pulse is opt-in and
/// owns its own storage, so the lead's settings model stays untouched.
enum LauncherKeys {
    static let enabled = "settings.launcher.enabled"
    static let hotkey = "settings.launcher.hotkey"
}

/// Owns the Pulse panel, its hotkey and its search lifecycle. The lead wires
/// `start()` / `stop()` into AppDelegate; nothing registers a global key until
/// the owner explicitly turns Pulse on.
@MainActor
final class LauncherCenter: ObservableObject {
    static let shared = LauncherCenter()

    @Published private(set) var isEnabled = false
    @Published private(set) var hotkey = KeyCombo(keyCode: kVK_Space, modifiers: optionKey)
    /// A plain-English reason when macOS refuses the chosen shortcut.
    @Published private(set) var registrationFailure: String?
    @Published private(set) var isOpen = false
    @Published var query = ""
    @Published private(set) var sections: [LauncherSection] = []
    @Published private(set) var evaluation: LauncherEvaluation?
    @Published private(set) var selectedID: String?

    private let hotKeys = LauncherHotKeyCenter()
    private let defaults: UserDefaults
    private let fileSearch = LauncherFileSearch()
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private var appCache: [LauncherAppRecord] = []
    private var isRecordingHotkey = false
    private lazy var panel = LauncherPanel(center: self)

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        loadPreferences()
    }

    // MARK: Lifecycle

    func start() {
        loadPreferences()
        refreshApps()
        registerHotkey()
    }

    func stop() {
        hotKeys.unregisterAll()
        fileSearch.cancel()
        searchTask?.cancel()
        searchTask = nil
        close()
    }

    private func loadPreferences() {
        isEnabled = defaults.bool(forKey: LauncherKeys.enabled)
        if let stored = defaults.string(forKey: LauncherKeys.hotkey), let combo = KeyCombo(stored: stored) {
            hotkey = combo
        }
    }

    /// Pulse is never auto-enabled: the toggle in Settings is the only path.
    func setEnabled(_ value: Bool) {
        isEnabled = value
        defaults.set(value, forKey: LauncherKeys.enabled)
        registerHotkey()
        if !value { close() }
    }

    func setHotkey(_ combo: KeyCombo) {
        hotkey = combo
        defaults.set(combo.stored, forKey: LauncherKeys.hotkey)
        registerHotkey()
    }

    /// The recorder needs the hotkey for itself, exactly like ShortcutCenter.
    func suspendHotkey() {
        isRecordingHotkey = true
        hotKeys.unregisterAll()
    }

    func resumeHotkey() {
        isRecordingHotkey = false
        registerHotkey()
    }

    private func registerHotkey() {
        registrationFailure = nil
        // Before the guard: turning Pulse off must give the shortcut back.
        hotKeys.unregisterAll()
        guard isEnabled, !isRecordingHotkey, !AppRuntime.isIsolated else { return }
        let combo = hotkey
        let ok = hotKeys.register(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] in
            onMain { self?.toggle() }
        }
        if !ok { registrationFailure = Self.conflictNote(for: combo) }
    }

    /// Testable copy. It names the shortcut and states plainly that Pulse will
    /// not steal a key another app or macOS already owns.
    static func conflictNote(for combo: KeyCombo) -> String {
        "\(combo.display) is already in use by another app or macOS. Pick a different shortcut below — Pulse won’t take over a key someone else owns."
    }

    static var defaultConflictNote: String {
        conflictNote(for: KeyCombo(keyCode: kVK_Space, modifiers: optionKey))
    }

    // MARK: Panel

    func open() {
        guard isEnabled else { return }
        query = ""
        sections = []
        evaluation = nil
        selectedID = nil
        panel.placeAndShow()
        isOpen = true
        refreshApps()
    }

    func close() {
        guard isOpen else { return }
        panel.orderOut(nil)
        isOpen = false
    }

    func toggle() {
        isOpen ? close() : open()
    }

    // MARK: Search

    func setQuery(_ text: String) {
        query = text
        searchGeneration += 1
        let generation = searchGeneration
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            fileSearch.cancel()
            sections = []
            evaluation = nil
            selectedID = nil
            return
        }
        searchTask = Task { @MainActor in
            // A short dwell keeps a fast typist from launching a query per key.
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, generation == searchGeneration else { return }
            await runSearch(trimmed, generation: generation)
        }
    }

    private func runSearch(_ text: String, generation: Int) async {
        var candidates = localCandidates(for: text)
        let hits = await fileSearch.search(text)
        guard generation == searchGeneration else { return }
        candidates += LauncherSources.fileCandidates(hits)

        let ranked = LauncherRanking.ranked(candidates, query: text, cap: LauncherLimits.rankingPool)
        sections = LauncherSources.grouped(ranked)
        let flat = sections.flatMap(\.items)
        selectedID = flat.first?.id

        guard LauncherEvaluator.looksEvaluable(text) else {
            evaluation = nil
            return
        }
        let result = await LauncherEvaluator.evaluate(query: text)
        guard generation == searchGeneration else { return }
        evaluation = result
    }

    private func localCandidates(for text: String) -> [LauncherCandidate] {
        var candidates: [LauncherCandidate] = []
        candidates += LauncherSources.appCandidates(appCache)
        candidates += LauncherSources.settingsCandidates(routes: SettingsRoute.allCases)
        candidates += LauncherSources.snippetCandidates(LauncherSnippets.load(from: defaults))

        let clips = ClipboardService.shared.items.prefix(60).map {
            ClipboardRecord(
                id: $0.id.uuidString,
                title: $0.previewText,
                subtitle: "\($0.typeLabel) · \($0.timeFormatted)"
            )
        }
        candidates += LauncherSources.clipCandidates(clips)
        candidates += LauncherSources.windowCandidates(WindowList.onScreen())
        return candidates
    }

    func refreshApps() {
        appCache = LauncherSources.discoverApps()
    }

    var flatItems: [LauncherItem] { sections.flatMap(\.items) }

    // MARK: Keyboard navigation and activation

    func moveSelection(_ delta: Int) {
        let rows = flatItems
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(current + delta, 0), rows.count - 1)
        selectedID = rows[next].id
    }

    func select(_ item: LauncherItem) { selectedID = item.id }

    func activateSelected() {
        guard let selectedID, let item = flatItems.first(where: { $0.id == selectedID }) else { return }
        activate(item)
    }

    func activate(_ item: LauncherItem) {
        switch item.payload {
        case .app(let path), .file(let path):
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .settingsPane(let raw):
            guard let route = SettingsRoute(rawValue: raw) else { return }
            NotificationCenter.default.post(name: .droppyOpenSettings, object: route)
        case .clip(let id):
            guard let clip = ClipboardService.shared.items.first(where: { $0.id.uuidString == id }) else { return }
            copy(clip.text)
        case .snippet(let id):
            guard let snippet = LauncherSnippets.load(from: defaults).first(where: { $0.id == id }) else { return }
            copy(snippet.text)
        case .window(let owner):
            NSWorkspace.shared.runningApplications
                .first { $0.localizedName == owner }?
                .activate(options: [.activateAllWindows])
        }
        close()
    }

    func copyEvaluation() {
        guard let evaluation else { return }
        copy(LauncherEvaluator.display(evaluation).title)
        close()
    }

    private func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

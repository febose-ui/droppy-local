import AppKit
import Carbon.HIToolbox
import CoreServices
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

    /// ⇧⌥ Space — the current default. The previous default ate a real
    /// text-entry behaviour, so it had to move; see `legacyDefaultHotkey`.
    static let defaultHotkey = KeyCombo(keyCode: kVK_Space, modifiers: shiftKey | optionKey)
    /// ⌥ Space, the pre-pass-2 default. Bare Option-Space is how macOS types
    /// a non-breaking space in every app, so a global hotkey on it blocked
    /// NBSP entry system-wide while Pulse was on.
    static let legacyDefaultHotkey = KeyCombo(keyCode: kVK_Space, modifiers: optionKey)

    @Published private(set) var isEnabled = false
    @Published private(set) var hotkey = defaultHotkey
    /// A plain-English reason when the chosen shortcut is refused or known
    /// to collide. Nil while the key is cleanly ours.
    @Published private(set) var registrationFailure: String?
    /// Why the last activation failed, in user language. Stays set until the
    /// next successful action or keystroke — the panel does not close on
    /// failure, because a failure the user cannot see never happened.
    @Published private(set) var actionFailure: String?
    /// Carbon's latest answer to our registration attempt; `.inactive`
    /// while Pulse is off, the recorder is open, or an isolated review runs.
    @Published private(set) var hotkeyRegistration: HotKeyRegistration = .inactive
    @Published private(set) var isOpen = false
    @Published var query = ""
    @Published private(set) var sections: [LauncherSection] = []
    @Published private(set) var evaluation: LauncherEvaluation?
    @Published private(set) var selectedID: String?
    /// Bumped every time results publish — local first, then again when the
    /// file index merges — so tests await it instead of guessing whether an
    /// empty result set has arrived yet.
    @Published private(set) var resultsVersion = 0

    /// The type-ahead dwell before a keystroke starts a search; tests zero
    /// it to time the pipeline without the deliberate debounce.
    var searchDwell: UInt64 = 80_000_000
    /// Live providers, injectable in tests. Clips arrive as raw items and
    /// are adapted by `LauncherSources.clipRecords`; windows come from the
    /// CGWindowList seam.
    var clipItems: () -> [ClipboardItem] = { ClipboardService.shared.items }
    var windowEntries: () -> [WindowEntry] = { WindowList.onScreen() }

    private let hotKeys = LauncherHotKeyCenter()
    private let defaults: UserDefaults
    private let fileSearch = LauncherFileSearch()
    private let appRecordsLoader: @Sendable () -> [LauncherAppRecord]
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private var indexedAppCandidates: [LauncherCandidate] = []
    private var appRefreshGeneration = 0
    private var isRecordingHotkey = false
    private var previewSearchDisabled = false
    private lazy var panel = LauncherPanel(center: self)

    init(defaults: UserDefaults = .droppy,
         appRecordsLoader: @escaping @Sendable () -> [LauncherAppRecord] = { LauncherSources.discoverApps() }) {
        self.defaults = defaults
        self.appRecordsLoader = appRecordsLoader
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
        hotkeyRegistration = .inactive
        searchGeneration += 1
        fileSearch.cancel()
        searchTask?.cancel()
        searchTask = nil
        appRefreshGeneration += 1
        close()
    }

    private func loadPreferences() {
        isEnabled = defaults.bool(forKey: LauncherKeys.enabled)
        hotkey = Self.resolvedHotkey(from: defaults)
    }

    /// Reads the stored combo, upgrading the old ⌥ Space default to ⇧⌥
    /// Space. A stored copy of the old default migrates even if someone
    /// re-recorded it on purpose — the two are indistinguishable, and
    /// keeping it would keep the NBSP collision. Anything else the owner
    /// recorded is left alone, as is a missing or unreadable value.
    static func resolvedHotkey(from defaults: UserDefaults) -> KeyCombo {
        guard let stored = defaults.string(forKey: LauncherKeys.hotkey),
              let combo = KeyCombo(stored: stored) else { return defaultHotkey }
        guard combo == legacyDefaultHotkey else { return combo }
        // Persist the upgrade so it only migrates once.
        defaults.set(defaultHotkey.stored, forKey: LauncherKeys.hotkey)
        return defaultHotkey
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
        hotkeyRegistration = .inactive
    }

    func resumeHotkey() {
        isRecordingHotkey = false
        registerHotkey()
    }

    private func registerHotkey() {
        registrationFailure = nil
        // Before the guard: turning Pulse off must give the shortcut back.
        hotKeys.unregisterAll()
        guard isEnabled, !isRecordingHotkey, !AppRuntime.isIsolated else {
            hotkeyRegistration = .inactive
            return
        }
        let combo = hotkey
        let status = hotKeys.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] in
            onMain { self?.toggle() }
        }
        hotkeyRegistration = status
        if status != .registered { registrationFailure = Self.conflictNote(for: combo) }
    }

    /// macOS behaviours `combo` collides with even though Carbon would let
    /// us register it — surfaced proactively, before any refusal. ⌥ Space's
    /// non-breaking-space note is the headline case.
    static func advisories(for combo: KeyCombo) -> [HotKeyAdvisory] {
        HotKeyAdvisor.advisories(for: combo)
    }

    /// Advisories for the currently stored combo; a settings row can show
    /// these whether or not registration has been refused.
    var hotkeyAdvisories: [HotKeyAdvisory] { Self.advisories(for: hotkey) }

    /// Testable refusal copy: names the known rival when the combo collides
    /// with a macOS behaviour, states plainly that Pulse won't take a key
    /// someone else owns otherwise.
    static func conflictNote(for combo: KeyCombo) -> String {
        HotKeyAdvisor.refusalNote(for: combo)
    }

    /// The note the current default would produce if refused.
    static var defaultConflictNote: String {
        conflictNote(for: defaultHotkey)
    }

    // MARK: Panel

    func open() {
        guard isEnabled else { return }
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        fileSearch.cancel()
        query = ""
        sections = []
        evaluation = nil
        selectedID = nil
        actionFailure = nil
        panel.placeAndShow()
        isOpen = true
        refreshApps()
    }

    /// Runtime-memory probes need the real panel and content lifecycle but
    /// must never put a keyboard launcher on the owner's desktop. This path is
    /// compiled inert unless the isolated runtime probe is active.
    func presentOffscreenForRuntimeProbe() {
        guard RuntimeEnergyProbe.isActive else { return }
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        panel.orderBack(nil)
        isOpen = true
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
        guard !previewSearchDisabled else { return }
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
        actionFailure = nil
        searchTask = Task { @MainActor in
            // A short dwell keeps a fast typist from launching a query per key.
            try? await Task.sleep(nanoseconds: searchDwell)
            guard !Task.isCancelled, generation == searchGeneration else { return }
            await runSearch(trimmed, generation: generation)
        }
    }

    /// Local sources publish first; a slow Spotlight index must never hold
    /// apps, settings or Clips hostage. File hits merge on arrival, and the
    /// answer row lands whenever the evaluator finishes — neither waits on
    /// the other.
    private func runSearch(_ text: String, generation: Int) async {
        var candidates = localCandidates(for: text)
        publish(candidates, query: text)

        if LauncherEvaluator.looksEvaluable(text) {
            let resolved = await LauncherEvaluator.evaluate(query: text)
            guard !Task.isCancelled, generation == searchGeneration else { return }
            evaluation = resolved
        } else {
            evaluation = nil
        }

        let hits = await fileSearch.search(text)
        guard !Task.isCancelled, generation == searchGeneration else { return }
        candidates += LauncherSources.fileCandidates(hits)
        publish(candidates, query: text)
    }

    private func publish(_ candidates: [LauncherCandidate], query text: String) {
        let ranked = LauncherRanking.ranked(candidates, query: text, cap: LauncherLimits.rankingPool)
        sections = LauncherSources.grouped(ranked)
        let rows = sections.flatMap(\.items)
        // A merge must not steal a selection the pointer or ↑↓ already moved.
        selectedID = rows.contains(where: { $0.id == selectedID }) ? selectedID : rows.first?.id
        resultsVersion += 1
    }

    private func localCandidates(for text: String) -> [LauncherCandidate] {
        var candidates: [LauncherCandidate] = []
        candidates += indexedAppCandidates
        candidates += LauncherSources.settingsCandidates(routes: SettingsRoute.allCases)
        candidates += LauncherSources.snippetCandidates(LauncherSnippets.load(from: defaults))
        candidates += LauncherSources.clipCandidates(LauncherSources.clipRecords(clipItems()))
        candidates += LauncherSources.windowCandidates(windowEntries())
        return candidates
    }

    func refreshApps() {
        appRefreshGeneration += 1
        let generation = appRefreshGeneration
        let loader = appRecordsLoader
        Task { [weak self] in
            let candidates = await StructuredOffMain.immediate(priority: .utility) {
                let records = loader()
                return LauncherSources.appCandidates(records)
            }
            guard let self, self.appRefreshGeneration == generation else { return }
            self.indexedAppCandidates = candidates
            let activeQuery = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
            if self.isOpen, !activeQuery.isEmpty { self.setQuery(self.query) }
        }
    }

    var flatItems: [LauncherItem] { sections.flatMap(\.items) }

    /// Snapshot fixtures: publish a fixed result set without a search, so the
    /// render never asks Spotlight or the real clipboard for anything. A
    /// `TextField` can write its binding back on focus, which would otherwise
    /// start a real search and replace these rows.
    func seedForPreview(sections: [LauncherSection], query: String = "dro") {
        self.query = query
        self.sections = sections
        self.selectedID = sections.first?.items.first?.id
        previewSearchDisabled = true
        resultsVersion += 1
    }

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
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                return fail(L10n.f("%@ isn't there any more — it may have been moved or deleted. Search again to refresh the results.", item.title))
            }
            if !NSWorkspace.shared.open(url) {
                return fail(L10n.f("macOS couldn't open %@. Try opening it from Finder instead.", item.title))
            }
        case .settingsPane(let raw):
            guard let route = SettingsRoute(rawValue: raw) else { return }
            NotificationCenter.default.post(name: .droppyOpenSettings, object: route)
        case .clip(let id):
            guard let clip = ClipboardService.shared.items.first(where: { $0.id.uuidString == id }) else {
                return fail(L10n.s("That clip isn't in your history any more — it may have expired. Search again to refresh the results."))
            }
            copy(clip.text)
        case .snippet(let id):
            guard let snippet = LauncherSnippets.load(from: defaults).first(where: { $0.id == id }) else {
                return fail(L10n.s("That snippet was deleted. Search again to refresh the results."))
            }
            copy(snippet.text)
        case .window(let owner):
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == owner }) else {
                return fail(L10n.f("%@ isn't running any more. Search again to refresh the results.", owner))
            }
            app.activate(options: [.activateAllWindows])
        }
        actionFailure = nil
        close()
    }

    private func fail(_ message: String) {
        actionFailure = message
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

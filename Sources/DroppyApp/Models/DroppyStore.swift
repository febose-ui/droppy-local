import AppKit
import Combine
import Foundation
import SwiftUI

/// Small shared state for the island: sound preference, accent colour, finish,
/// notes and local homework tick-offs. Persisted to standard UserDefaults so the
/// menu bar, window and notch HUD stay in sync.
@MainActor
final class DroppyStore: ObservableObject {
    static let liquidDefaultKey = "islandFinish.liquidDefault.v1"
    @Published var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: "soundEnabled") }
    }
    @Published var accentHex: String {
        didSet { defaults.set(accentHex, forKey: "accentHex") }
    }
    @Published var finish: IslandFinish {
        didSet { defaults.set(finish.rawValue, forKey: "islandFinish") }
    }

    /// Saved to `notesDatabase` when there is one (the real app), else to
    /// `islandNotes.v1` in `defaults` as before (tests, reviews, a database
    /// that wouldn't open).
    @Published var notes: [IslandNote] {
        didSet {
            notesRevision &+= 1
            invalidatePinnedNoteCache()
            if let notesDatabase {
                notesDatabase.save(notes)
            } else if let data = try? JSONEncoder().encode(notes) {
                defaults.set(data, forKey: NotesDatabase.legacyKey)
            }
        }
    }
    private(set) var notesRevision: UInt64 = 0
    private let notesDatabase: NotesDatabase?

    /// Waits for pending note writes; called on quit.
    func flushNotes() { notesDatabase?.flush() }

    @Published var menuIcon: IslandMenuIcon {
        didSet { defaults.set(menuIcon.rawValue, forKey: "islandMenuIcon") }
    }
    @Published var showPinnedNote: Bool {
        didSet {
            invalidatePinnedNoteCache()
            defaults.set(showPinnedNote, forKey: "showPinnedNote")
        }
    }
    @Published var hoverToExpand: Bool {
        didSet { defaults.set(hoverToExpand, forKey: "hoverToExpand") }
    }
    @Published var stayAwakeEnabled: Bool {
        didSet {
            defaults.set(stayAwakeEnabled, forKey: "stayAwakeEnabled")
            if stayAwakeEnabled {
                stayAwakeEndsAt = StayAwakeDuration(minutes: stayAwakeDurationMinutes).endDate()
                AwakeService.shared.setActive(true, endsAt: stayAwakeEndsAt)
            } else {
                stayAwakeEndsAt = nil
                AwakeService.shared.setActive(false)
            }
        }
    }
    /// Minutes for an Amphetamine-style timed session; zero means indefinite.
    @Published var stayAwakeDurationMinutes: Int {
        didSet {
            defaults.set(stayAwakeDurationMinutes, forKey: "stayAwakeDurationMinutes")
            if stayAwakeEnabled {
                stayAwakeEndsAt = StayAwakeDuration(minutes: stayAwakeDurationMinutes).endDate()
                AwakeService.shared.setActive(true, endsAt: stayAwakeEndsAt)
            }
        }
    }
    /// Absolute end of the current timed session. Indefinite sessions have no
    /// end; persisting the date lets a relaunch resume only the remaining time.
    @Published private(set) var stayAwakeEndsAt: Date? {
        didSet {
            if let stayAwakeEndsAt {
                defaults.set(stayAwakeEndsAt, forKey: "stayAwakeEndsAt")
            } else {
                defaults.removeObject(forKey: "stayAwakeEndsAt")
            }
        }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            guard launchAtLogin != oldValue else { return }
            LaunchAtLoginService.shared.setEnabled(launchAtLogin)
        }
    }
    @Published var pinnedNoteID: UUID? {
        didSet {
            invalidatePinnedNoteCache()
            defaults.set(pinnedNoteID?.uuidString, forKey: "pinnedNoteID")
        }
    }
    /// Homework the user has ticked off, by timetable entry ID. Droppy never
    /// writes back to StudyEnhanced or Canvas; this is local only.
    @Published private(set) var completedHomework: Set<String> {
        didSet { defaults.set(Array(completedHomework).sorted(), forKey: "homeworkDone.v1") }
    }

    func isDone(_ homework: CalendarEntry) -> Bool {
        completedHomework.contains(homework.id)
    }

    func toggleDone(_ homework: CalendarEntry) {
        if completedHomework.contains(homework.id) {
            completedHomework.remove(homework.id)
        } else {
            completedHomework.insert(homework.id)
        }
    }

    func toggleHomeworkDone(_ homework: CalendarEntry) {
        toggleDone(homework)
    }

    func pendingHomework(_ list: [CalendarEntry]) -> [CalendarEntry] {
        list.filter { !isDone($0) }
    }

    /// Tasks typed into the Homework page's quick-add field. Local only.
    @Published private(set) var localTasks: [LocalTask] {
        didSet {
            localTasksRevision &+= 1
            if let data = try? JSONEncoder().encode(localTasks) {
                defaults.set(data, forKey: "localTasks.v1")
            }
        }
    }
    private var localTasksRevision: UInt64 = 0
    private var allHomeworkCache: (canvas: [CalendarEntry], localRevision: UInt64, merged: [CalendarEntry])?
    private var calendarHomeworkCache: (calendarID: ObjectIdentifier, homeworkRevision: UInt64, localRevision: UInt64, merged: [CalendarEntry])?

    /// Canvas deadlines and local tasks together, soonest first.
    func allHomework(_ canvas: [CalendarEntry]) -> [CalendarEntry] {
        if let cache = allHomeworkCache,
           cache.localRevision == localTasksRevision,
           cache.canvas == canvas {
            return cache.merged
        }
        let merged = HomeworkBoard.sorted(canvas + localTasks.map(HomeworkBoard.entry(for:)))
        allHomeworkCache = (canvas, localTasksRevision, merged)
        return merged
    }

    /// O(1) revision-checked merged homework for SwiftUI views observing a
    /// `CalendarService`, avoiding deep `[CalendarEntry]` equality scans per body.
    func allHomework(from calendar: CalendarService) -> [CalendarEntry] {
        let calID = ObjectIdentifier(calendar)
        let hwRev = calendar.homeworkRevision
        if let cache = calendarHomeworkCache,
           cache.calendarID == calID,
           cache.homeworkRevision == hwRev,
           cache.localRevision == localTasksRevision {
            return cache.merged
        }
        let merged = allHomework(calendar.homework)
        calendarHomeworkCache = (calID, hwRev, localTasksRevision, merged)
        return merged
    }

    /// Imports one task at a time: a single damaged entry (a bad `due`, or a
    /// format from an older build) must not make the whole saved list vanish.
    /// The same element-by-element rule notes already use on import.
    private static func decodeLocalTasks(_ data: Data) -> [LocalTask] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        let decoder = JSONDecoder()
        return array.compactMap { element in
            guard JSONSerialization.isValidJSONObject(element),
                  let item = try? JSONSerialization.data(withJSONObject: element),
                  let task = try? decoder.decode(LocalTask.self, from: item) else { return nil }
            return task
        }
    }

    /// Adds the task `text` describes; nil when there was no title in it.
    @discardableResult
    func addLocalTask(from text: String, now: Date = Date()) -> LocalTask? {
        guard let task = HomeworkBoard.parseQuickAdd(text, now: now) else { return nil }
        localTasks.append(task)
        return task
    }

    func removeLocalTask(_ entry: CalendarEntry) {
        guard let id = HomeworkBoard.localID(entry) else { return }
        localTasks.removeAll { $0.id == id }
        completedHomework.remove(entry.id)
    }

    private var cachedPinnedNote: IslandNote?
    private var pinnedNoteCacheValid = false
    private var cachedPendingNotesCount: Int?

    private func invalidatePinnedNoteCache() {
        pinnedNoteCacheValid = false
        cachedPinnedNote = nil
        cachedPendingNotesCount = nil
    }

    var pendingNotesCount: Int {
        if let cachedPendingNotesCount { return cachedPendingNotesCount }
        var count = 0
        for note in notes where !note.isCompleted { count += 1 }
        cachedPendingNotesCount = count
        return count
    }

    var starredNotes: [IslandNote] {
        notes.filter { $0.isImportant }
    }

    var pinnedNote: IslandNote? {
        guard showPinnedNote else { return nil }
        if pinnedNoteCacheValid { return cachedPinnedNote }
        var fallback: IslandNote?
        var exact: IslandNote?
        let targetID = pinnedNoteID
        for note in notes {
            guard note.isImportant, !note.isCompleted,
                  note.text.contains(where: { !$0.isWhitespace && !$0.isNewline }) else { continue }
            if fallback == nil { fallback = note }
            if let targetID, note.id == targetID {
                exact = note
                break
            }
            if targetID == nil { break }
        }
        let resolved = exact ?? fallback
        cachedPinnedNote = resolved
        pinnedNoteCacheValid = true
        return resolved
    }

    /// Must follow the left wing's priority in `IslandCompactPill`: player,
    /// then the charging badge, then the pinned note, then battery / clock.
    func compactExtraWidth(hasPhysicalNotch: Bool, isPlaying: Bool, isLive: Bool = false, agentsWorking: Bool = false, approvalPending: Bool = false) -> CGFloat {
        if approvalPending { return 320 }
        if isLive { return hasPhysicalNotch ? 240 : 180 }
        // Agents lead the pill as compact icons and a count; the task text is
        // only in the tooltip/menu now, so this reserve is much smaller than
        // the approval/note text allowance. Music moves to the right wing.
        if agentsWorking { return 200 }
        if isPlaying { return hasPhysicalNotch ? 168 : 96 }
        if SystemStatsService.shared.isChargingHUDActive {
            return hasPhysicalNotch ? 240 : 180
        }
        return pinnedNote != nil ? 320 : (hasPhysicalNotch ? 168 : 96)
    }

    private let defaults: UserDefaults
    private var awakeExpiryCancellable: AnyCancellable?

    var accentColor: Color { DroppyPalette.color(accentHex) }

    init(defaults: UserDefaults = .droppy, notesDatabase: NotesDatabase? = nil) {
        self.defaults = defaults
        self.notesDatabase = notesDatabase
        soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        menuIcon = IslandMenuIcon(rawValue: defaults.string(forKey: "islandMenuIcon") ?? "") ?? .stack
        showPinnedNote = defaults.object(forKey: "showPinnedNote") as? Bool ?? true
        hoverToExpand = defaults.object(forKey: "hoverToExpand") as? Bool ?? true
        stayAwakeEnabled = defaults.object(forKey: "stayAwakeEnabled") as? Bool ?? false
        stayAwakeDurationMinutes = defaults.object(forKey: "stayAwakeDurationMinutes") as? Int ?? 0
        stayAwakeEndsAt = defaults.object(forKey: "stayAwakeEndsAt") as? Date
        launchAtLogin = defaults.object(forKey: "launchAtLogin") as? Bool ?? false
        pinnedNoteID = defaults.string(forKey: "pinnedNoteID").flatMap(UUID.init(uuidString:))
        completedHomework = Set(defaults.stringArray(forKey: "homeworkDone.v1") ?? [])
        localTasks = defaults.data(forKey: "localTasks.v1")
            .map(Self.decodeLocalTasks) ?? []
        if let notesDatabase {
            notesDatabase.importLegacy(from: defaults)
            notes = notesDatabase.loadAll()
        } else {
            notes = defaults.data(forKey: NotesDatabase.legacyKey)
                .flatMap { try? JSONDecoder().decode([IslandNote].self, from: $0) } ?? []
        }
        accentHex = defaults.string(forKey: "accentHex") ?? DroppyPalette.defaultAccent
        // Pass 24 (2026-12-05): the owner asked for a liquid-glass island, so
        // Liquid Glass is the default and any earlier choice (including the
        // 2026-11-11 move to Black) is moved to it once; picking another
        // finish afterwards sticks.
        if defaults.bool(forKey: Self.liquidDefaultKey) {
            finish = IslandFinish(rawValue: defaults.string(forKey: "islandFinish") ?? "") ?? .liquid
        } else {
            finish = .liquid
            defaults.set(true, forKey: Self.liquidDefaultKey)
            defaults.set(IslandFinish.liquid.rawValue, forKey: "islandFinish")
        }

        if stayAwakeEnabled {
            let duration = StayAwakeDuration(minutes: stayAwakeDurationMinutes)
            if duration.minutes > 0, let end = stayAwakeEndsAt, end <= Date() {
                stayAwakeEnabled = false
            } else {
                if duration.minutes > 0, stayAwakeEndsAt == nil {
                    stayAwakeEndsAt = duration.endDate()
                }
                if duration.minutes == 0, stayAwakeEndsAt != nil {
                    stayAwakeEndsAt = nil
                }
                AwakeService.shared.setActive(true, endsAt: stayAwakeEndsAt)
            }
        }
        awakeExpiryCancellable = AwakeService.shared.$automaticExpiryCount
            .dropFirst()
            .sink { [weak self] _ in
                // `automaticExpiryCount` is only published inside AwakeService's
                // MainActor expiry path, so this emission is already isolated.
                MainActor.assumeIsolated { self?.stayAwakeEnabled = false }
            }
        // The system's login-item list is the truth: the user can remove Droppy
        // in System Settings, and the stored flag would otherwise disagree.
        let loginService = LaunchAtLoginService.shared
        if loginService.isSupported, loginService.isEnabled != launchAtLogin {
            launchAtLogin = loginService.isEnabled
        }
    }

    func toggleStayAwake() {
        stayAwakeEnabled.toggle()
        playFeedback("Pop")
    }

    @discardableResult
    func addNote(text: String, isImportant: Bool = false, dueAt: Date? = nil, dueHasTime: Bool = true,
                 body: String = "", attachments: [NoteAttachment] = []) -> IslandNote {
        // Only finite orders count: a non-finite sortIndex from an unsaved
        // source must not poison the next note (it can't be encoded, and it
        // breaks ordering). Lenient decoding keeps such values off disk.
        let highest = notes.map(\.sortIndex).filter(\.isFinite).max() ?? -1
        let note = IslandNote(text: text, isImportant: isImportant, dueAt: dueAt, dueHasTime: dueHasTime, body: body,
                              attachments: attachments, sortIndex: highest + 1)
        notes.append(note)
        return note
    }

    func toggleNoteCompleted(_ id: UUID) {
        updateNote(id: id) { $0.isCompleted.toggle() }
    }

    func toggleNoteImportant(_ id: UUID) {
        updateNote(id: id) { $0.isImportant.toggle() }
    }

    func updateNote(id: UUID, _ update: (inout IslandNote) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes[index]
        update(&note)
        note.refreshDerived()
        guard note != notes[index] else { return }
        notes[index] = note
    }

    func deleteNote(id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        rememberRemoval([NoteRemoval.Entry(index: index, note: note)])
    }

    /// Removes every finished note; pending ones stay.
    func clearCompletedNotes() {
        let entries = notes.enumerated().filter { $0.element.isCompleted }.map { NoteRemoval.Entry(index: $0.offset, note: $0.element) }
        guard !entries.isEmpty else { return }
        notes.removeAll { $0.isCompleted }
        rememberRemoval(entries)
    }

    /// Drags `id` into `target`'s place (below it when moving down, above it when
    /// moving up; to the end of its group with nil), within the same reorder
    /// group, then renumbers the pending notes' sortIndex so the order is saved.
    @discardableResult
    func moveNote(_ id: UUID, to target: UUID?) -> Bool {
        var pending = NoteDue.ordered(notes).pending
        guard let from = pending.firstIndex(where: { $0.id == id }), let group = NoteDue.reorderGroup(pending[from]) else { return false }
        if let target {
            guard target != id, let targetNote = pending.first(where: { $0.id == target }),
                  NoteDue.reorderGroup(targetNote) == group else { return false }
        }
        let movingDown = target.flatMap { t in pending.firstIndex { $0.id == t } }.map { $0 > from } ?? true
        let moving = pending.remove(at: from)
        let insertAt: Int
        if let target, let index = pending.firstIndex(where: { $0.id == target }) {
            insertAt = movingDown ? index + 1 : index
        } else {
            insertAt = (pending.lastIndex { NoteDue.reorderGroup($0) == group } ?? (pending.count - 1)) + 1
        }
        pending.insert(moving, at: insertAt)
        let order = Dictionary(uniqueKeysWithValues: pending.enumerated().map { ($0.element.id, Double($0.offset)) })
        var updated = notes
        for index in updated.indices { if let position = order[updated[index].id] { updated[index].sortIndex = position } }
        guard updated != notes else { return false }
        notes = updated
        return true
    }

    // MARK: Undo

    /// Deletes and clears, newest last, so ⌘Z can walk back through them.
    @Published private(set) var noteRemovals: [NoteRemoval] = []
    static let undoDepth = 20

    private func rememberRemoval(_ entries: [NoteRemoval.Entry], now: Date = Date()) {
        noteRemovals.append(NoteRemoval(entries: entries, at: now))
        if noteRemovals.count > Self.undoDepth { noteRemovals.removeFirst(noteRemovals.count - Self.undoDepth) }
    }

    /// Puts the last deleted or cleared notes back where they were, unchanged.
    @discardableResult
    func undoNoteRemoval() -> Bool {
        guard let removal = noteRemovals.popLast() else { return false }
        var restored = notes
        // Ascending original positions put each note back in its own slot.
        for entry in removal.entries.sorted(by: { $0.index < $1.index }) where !restored.contains(where: { $0.id == entry.note.id }) {
            restored.insert(entry.note, at: min(entry.index, restored.count))
        }
        notes = restored
        return true
    }

    func playFeedback(_ name: String) {
        guard soundEnabled else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}

/// Notes taken away by a delete or a clear, with where each one was.
struct NoteRemoval: Identifiable, Equatable {
    struct Entry: Equatable {
        let index: Int
        let note: IslandNote
    }
    let id = UUID()
    let entries: [Entry]
    let at: Date

    /// "Deleted" for one note, "Cleared 3" for a batch.
    var label: String { entries.count == 1 ? "Deleted" : "Cleared \(entries.count)" }
}


import AppKit
import Combine
import Foundation
import UserNotifications

/// How far a snooze pushes a reminder.
enum NoteSnooze: String, CaseIterable, Identifiable {
    case fifteenMinutes = "snooze.15m", oneHour = "snooze.1h", tomorrow = "snooze.tomorrow"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .fifteenMinutes: L10n.s("15 minutes")
        case .oneHour: L10n.s("1 hour")
        case .tomorrow: L10n.s("Tomorrow morning")
        }
    }

    /// Tomorrow means 9:00 the next day.
    func date(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteenMinutes: return now.addingTimeInterval(15 * 60)
        case .oneHour: return now.addingTimeInterval(3600)
        case .tomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        }
    }
}

/// Reminders for notes with a due date: a system notification at the time
/// (Snooze 15m / 1h / Tomorrow, Mark done), and, while Droppy runs, a short
/// Live Activity on the closed notch with the note's text, unless a Focus such
/// as Do Not Disturb is on. Off in tests, reviews and isolated runs.
@MainActor
final class NoteReminders: NSObject {
    static let shared = NoteReminders()
    static let category = "droppy.note"
    static let markDoneAction = "note.done"
    /// A reminder that was missed by more than this (Droppy wasn't running) doesn't flash the notch.
    nonisolated static let pulseWindow: TimeInterval = 10 * 60

    /// Opens the island on Notes; set by the app delegate.
    var openNotes: () -> Void = {}

    private weak var store: DroppyStore?
    private var center: UNUserNotificationCenter?
    private var subscription: AnyCancellable?
    private var timer: Timer?
    private var scheduled: [String: Date] = [:]
    private var askedPermission = false

    // MARK: Rules

    /// Notes whose reminder is still ahead, by notification identifier.
    nonisolated static func plan(_ notes: [IslandNote], now: Date) -> [String: Date] {
        var result: [String: Date] = [:]
        for note in notes where !note.isCompleted {
            guard let time = note.reminderTime, time > now, note.remindedFor != time else { continue }
            result[identifier(note.id)] = time
        }
        return result
    }

    /// Notes whose reminder time has come and not yet been handled, and
    /// whether each is recent enough to flash the notch for.
    nonisolated static func due(_ notes: [IslandNote], now: Date) -> [(note: IslandNote, pulse: Bool)] {
        notes.compactMap { note in
            guard !note.isCompleted, let time = note.reminderTime, time <= now, note.remindedFor != time else { return nil }
            return (note, now.timeIntervalSince(time) <= pulseWindow)
        }
    }

    nonisolated static func identifier(_ id: UUID) -> String { "note-\(id.uuidString)" }

    /// Do Not Disturb or another Focus, read from the Focus store in the
    /// user's Library (no permission needed). Unreadable means "not focused".
    nonisolated static func isFocusActive(home: URL = AppRuntime.home) -> Bool {
        let file = home.appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")
        guard let data = try? Data(contentsOf: file),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = object["data"] as? [[String: Any]] else { return false }
        return entries.contains { ($0["storeAssertionRecords"] as? [Any])?.isEmpty == false }
    }

    // MARK: Running

    func start(store: DroppyStore) {
        guard !AppRuntime.isIsolated, Bundle.main.bundleURL.pathExtension == "app" else { return }
        self.store = store
        let center = UNUserNotificationCenter.current()
        self.center = center
        center.delegate = self
        let snoozes = NoteSnooze.allCases.map { UNNotificationAction(identifier: $0.rawValue, title: L10n.f("Snooze %@", $0.title)) }
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: snoozes + [UNNotificationAction(identifier: Self.markDoneAction, title: L10n.s("Mark done"))],
            intentIdentifiers: [])])
        subscription = store.$notes
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    /// Re-plans notifications and the next in-app check after any change.
    func refresh(now: Date = Date()) {
        guard let store else { return }
        handleDue(now: now)
        let wanted = Self.plan(store.notes, now: now)
        if let center {
            let gone = scheduled.keys.filter { wanted[$0] == nil }
            if !gone.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(gone)) }
            if !wanted.isEmpty { askPermissionOnce() }
            for (id, time) in wanted where scheduled[id] != time {
                guard let note = store.notes.first(where: { Self.identifier($0.id) == id }) else { continue }
                center.add(request(for: note, at: time))
            }
        }
        scheduled = wanted
        timer?.invalidate()
        if let next = wanted.values.min() {
            let timer = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { _ in
                onMain { NoteReminders.shared.refresh() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            RuntimeTimerRegistry.shared.track(timer, label: "timer.notes.reminder")
            self.timer = timer
        }
    }

    func snooze(_ id: UUID, _ option: NoteSnooze, now: Date = Date()) {
        store?.updateNote(id: id) {
            $0.remindAt = option.date(from: now)
            $0.remindedFor = nil
        }
    }

    private func handleDue(now: Date) {
        guard let store else { return }
        for (note, pulse) in Self.due(store.notes, now: now) {
            let time = note.reminderTime
            store.updateNote(id: note.id) { $0.remindedFor = time }
            if pulse, !Self.isFocusActive() {
                LiveActivityCenter.shared.post("noteReminders", symbol: "bell.fill", tint: "#FBBF24", title: note.text,
                                               detail: NoteDue.label(note, now: now) ?? L10n.s("Reminder"), duration: 6)
            }
        }
    }

    private func request(for note: IslandNote, at time: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = note.text
        let firstLine = note.body.split(separator: "\n").first.map(String.init)
        content.body = firstLine ?? (note.dueAt.map { L10n.f("Due %@", NoteDue.label(due: $0, hasTime: note.dueHasTime, now: time)) } ?? L10n.s("Reminder"))
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.threadIdentifier = "droppy.notes"
        content.userInfo = ["noteID": note.id.uuidString]
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
        return UNNotificationRequest(identifier: Self.identifier(note.id), content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    /// macOS asks once; after that the answer lives in System Settings.
    private func askPermissionOnce() {
        guard !askedPermission, let center else { return }
        askedPermission = true
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    fileprivate func respond(action: String, noteID: UUID) {
        if let option = NoteSnooze(rawValue: action) {
            snooze(noteID, option)
        } else if action == Self.markDoneAction {
            store?.updateNote(id: noteID) { $0.isCompleted = true }
        } else if action == UNNotificationDefaultActionIdentifier {
            openNotes()
        }
    }
}

extension NoteReminders: UNUserNotificationCenterDelegate {
    /// Droppy is always the active app as far as macOS knows, so banners are asked for explicitly.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = (response.notification.request.content.userInfo["noteID"] as? String).flatMap(UUID.init(uuidString:))
        onMain {
            if let id { NoteReminders.shared.respond(action: action, noteID: id) }
        }
        completionHandler()
    }
}

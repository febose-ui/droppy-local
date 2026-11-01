import AppKit
import SwiftUI

/// Renders the app's surfaces to PNGs without showing a window.
/// Used for design review: `DROPPY_SNAPSHOT_DIR=/tmp/shots swift run`.
@MainActor
enum SnapshotRenderer {
    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_DIR"] else { return false }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)

        let previewDomain = "DroppyApp.SnapshotPreview"
        let previewDefaults = UserDefaults(suiteName: previewDomain)!
        previewDefaults.removePersistentDomain(forName: previewDomain)
        defer { previewDefaults.removePersistentDomain(forName: previewDomain) }
        let store = DroppyStore(defaults: previewDefaults)
        store.notes = [
            IslandNote(text: "Bring notes for tomorrow’s class", isImportant: true),
            IslandNote(text: "Review the geography case study"),
            IslandNote(text: "Pack school bag", isCompleted: true)
        ]


        let island = IslandState()
        let screenModel = IslandScreenModel(screen: NotchDetector.currentScreen())
        let geometry = NotchDetector.geometry()
        let compactSize = CGSize(
            width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false),
            height: geometry.compactFrame.height
        )
        render(NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }), size: compactSize, to: url.appendingPathComponent("notch-compact.png"))

        island.isExpanded = true
        for tab in NotchHUDView.Tab.allCases {
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: tab),
                size: notchSize(),
                to: url.appendingPathComponent("notch-\(tab.rawValue).png")
            )
        }

        // Render newly added tool and screenshot views
        for tool in NotchHUDView.ToolView.allCases {
            let filename: String
            switch tool {
            case .timer: filename = "notch-timer.png"
            case .pomodoro: filename = "notch-pomodoro-ruler.png"
            case .stats: filename = "notch-system-stats.png"
            case .agents: filename = "notch-agents.png"
            }
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTool: tool),
                size: notchSize(),
                to: url.appendingPathComponent(filename)
            )
        }

        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialClipboard: true),
            size: notchSize(),
            to: url.appendingPathComponent("notch-clipboard.png")
        )

        render(
            ScreenshotHUDView()
                .frame(width: 440)
                .padding(10),
            size: CGSize(width: 460, height: 75),
            to: url.appendingPathComponent("notch-screenshot-hud.png")
        )

        render(
            DroppyRulerSlider(value: .constant(50), range: 0...100, tintColor: Color(hex: 0x34D399))
                .frame(width: 420)
                .padding(10),
            size: CGSize(width: 440, height: 60),
            to: url.appendingPathComponent("notch-volume-ruler.png")
        )

        render(
            DroppyRulerSlider(value: .constant(0), range: 0...100, tintColor: Color(hex: 0x34D399), isMutedStyle: true)
                .frame(width: 420)
                .padding(10),
            size: CGSize(width: 440, height: 60),
            to: url.appendingPathComponent("notch-volume-ruler-muted.png")
        )

        render(
            MenuBarPopupView(store: store, displays: DisplaySummary(), onShowNotch: {}, onQuit: {}),
            size: CGSize(width: 360, height: 600),
            to: url.appendingPathComponent("menu.png")
        )

        render(
            IslandBackground(finish: .dynamic, cornerRadius: 24, tint: .blue, artwork: DropletArtwork.appIcon)
                .frame(width: 460, height: 140),
            size: CGSize(width: 460, height: 140),
            to: url.appendingPathComponent("island-tinted.png")
        )

        let previewCalendar = CalendarService()
        let today = Date()
        let samples: [(String, Int, Int, String, String)] = [
            ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF"),
            ("Global Perspectives", 10, 0, "Z2.08 · Miss Lourenço", "#FF9F0A"),
            ("Lunch", 13, 0, "", "#FF2D92"),
            ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B"),
            ("Free Period", 15, 0, "", "#8B5CF6"),
        ]
        var sample: [CalendarEntry] = []
        for (index, item) in samples.enumerated() {
            guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: today) else { continue }
            let minutes = item.0 == "Computer Science" || item.0 == "Geography" ? 90 : 60
            sample.append(CalendarEntry(
                id: "sample-\(index)", title: item.0, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
                isAllDay: false, calendarName: "School", colorHex: item.4,
                location: item.3.isEmpty ? nil : item.3
            ))
        }
        previewCalendar.seedForPreview(sample)
        render(
            IslandCalendarView(accent: DroppyUI.accent, calendar: previewCalendar)
                .padding(14)
                .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
            size: CGSize(width: 460, height: 300),
            to: url.appendingPathComponent("calendar-day.png")
        )

        // School views: a ticked-off homework item, and Today after school with
        // the next day's timetable (seeded, so it renders at any time of day).
        if let first = CalendarService.shared.homework.first {
            store.toggleDone(first)
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .homework),
                size: notchSize(),
                to: url.appendingPathComponent("notch-homework-done.png")
            )
            store.toggleDone(first)
        }
        let eveningCalendar = CalendarService()
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: today)) {
            let lessons: [(String, Int, Int, String, String, String)] = [
                ("Tutor Time", 8, 0, "Z2.08 · Mr Banad", "#3B5BDB", "sch-tutor-time"),
                ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF", "sch-computer-science"),
                ("Break", 11, 0, "", "#5E5CE6", "sch-break"),
                ("Maths", 11, 30, "Z2.10 · Mr Amado", "#8B5CF6", "sch-maths"),
                ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B", "sch-geography"),
            ]
            eveningCalendar.seedForPreview(lessons.enumerated().compactMap { index, item in
                guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: tomorrow) else { return nil }
                return CalendarEntry(
                    id: "evening-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: item.4,
                    location: item.3.isEmpty ? nil : item.3, category: item.5
                )
            })
        }
        render(
            IslandTodayView(store: store, calendar: eveningCalendar, open: { _ in })
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: CGSize(width: 460, height: 420),
            to: url.appendingPathComponent("today-after-school.png")
        )

        store.notes = []
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-empty.png")
        )

        // Revision for the next test, with StudyEnhanced deck progress seeded so
        // the card renders the same on any machine. Seven filler assignments
        // push past the six-row homework budget, so the "+1 more" expander and
        // its expanded list render the same everywhere too.
        if Calendar.current.date(byAdding: .day, value: 3, to: today) != nil {
            // Fixed hours so the render doesn't drift with the wall clock.
            func seededDate(daysFromToday: Int, hour: Int) -> Date? {
                guard let day = Calendar.current.date(byAdding: .day, value: daysFromToday, to: today) else { return nil }
                return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)
            }
            var homework: [CalendarEntry] = []
            if let testDate = seededDate(daysFromToday: 3, hour: 11) {
                homework.append(CalendarEntry(
                    id: "revision-test",
                    title: "Maths Cycle Test | Term 1 [Grade 11 A Level Mathematics (Year 1)]",
                    start: testDate, end: testDate.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: "#8B5CF6",
                    location: nil, category: "canvas-homework"
                ))
            }
            let fillers: [(String, String, Int, String, String)] = [
                ("Problem Set 3", "Computer Science", 2, "#0A84FF", "Grade 11 A Level Computer Science"),
                ("Rivers essay draft", "Geography", 3, "#32D74B", "Grade 11 A Level Geography"),
                ("Research log update", "Global Perspectives", 4, "#FF9F0A", "Grade 11 Global Perspectives"),
                ("Trig identities drill", "Mathematics", 5, "#8B5CF6", "Grade 11 A Level Mathematics (Year 1)"),
                ("Past paper 42", "Computer Science", 6, "#0A84FF", "Grade 11 A Level Computer Science"),
                ("Case study notes", "Geography", 7, "#32D74B", "Grade 11 A Level Geography"),
                ("Essay plan", "Global Perspectives", 8, "#FF9F0A", "Grade 11 Global Perspectives"),
            ]
            for (index, filler) in fillers.enumerated() {
                if let day = seededDate(daysFromToday: filler.2, hour: 17) {
                    homework.append(CalendarEntry(
                        id: "revision-filler-\(index)",
                        title: "\(filler.0) | \(filler.1) [\(filler.4)]",
                        start: day, end: day.addingTimeInterval(3600),
                        isAllDay: false, calendarName: "School", colorHex: filler.3,
                        location: nil, category: "canvas-homework"
                    ))
                }
            }
            CalendarService.shared.seedForPreview(homework)
        }
        RevisionService.shared.seedForPreview([
            RevisionTopic(id: "A Level|9709|P1-01-quadratics", stage: "A Level", subjectCode: "9709", title: "Quadratics", cardsDone: 0),
            RevisionTopic(id: "A Level|9709|01-differentiation", stage: "A Level", subjectCode: "9709", title: "Differentiation", cardsDone: 24),
        ])
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .homework),
            size: notchSize(),
            to: url.appendingPathComponent("notch-homework-revision.png")
        )
        PomodoroTimer.shared.startRevising("Maths")
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .focus),
            size: notchSize(),
            to: url.appendingPathComponent("notch-focus-revision.png")
        )
        PomodoroTimer.shared.reset()

        let model = FloatingPlayerModel()
        render(FloatingPlayerView(model: model), size: PlayerSize.player.contentSize, to: url.appendingPathComponent("player.png"))
        model.size = .mini
        render(FloatingPlayerView(model: model), size: PlayerSize.mini.contentSize, to: url.appendingPathComponent("player-mini.png"))
        model.size = .expanded
        render(FloatingPlayerView(model: model), size: PlayerSize.expanded.contentSize, to: url.appendingPathComponent("player-expanded.png"))

        return true
    }

    private static func notchSize() -> CGSize {
        let geometry = NotchDetector.geometry()
        return CGSize(width: min(460, geometry.expandedFrame.width), height: geometry.expandedFrame.height)
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.setFrame(NSRect(origin: .zero, size: size), display: true)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // Let SwiftUI settle (scroll layout, onAppear animations) before capture.
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("snapshot failed: \(url.lastPathComponent)")
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
        window.orderOut(nil)
        print("wrote \(url.lastPathComponent)")
    }
}

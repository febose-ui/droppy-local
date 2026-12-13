import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderHomeworkRevisionScene(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let url = scene.url
        let today = SnapshotRenderer.fixtureNow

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
    }
}

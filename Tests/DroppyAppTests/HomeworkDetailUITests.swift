import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class HomeworkDetailUITests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private var evidenceNow: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 18, minute: 30))!
    }

    private func due(_ now: Date, days: Int, hour: Int, minute: Int = 0) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: now))!
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func homework(
        _ id: String, title: String, due: Date, subject: String, notes: String? = nil
    ) -> CalendarEntry {
        CalendarEntry(
            id: id,
            title: "\(title) [Grade 11 A Level \(subject)]",
            start: due, end: due,
            isAllDay: false, calendarName: "School", colorHex: nil, location: nil,
            category: "canvas-homework",
            link: URL(string: "https://canvas.example.test/courses/assignments/\(id)"),
            notes: notes
        )
    }

    private func scanningFixtures(now: Date) -> (items: [CalendarEntry], done: Set<String>) {
        let sharedPrefix = "Coursework investigation: analyse the same evidence, compare two strategies and finish the evaluative final section"
        let overdueGeography = homework(
            "overdue-geography",
            title: "\(sharedPrefix) in a structured write-up (11R/Geog-A/S)",
            due: due(now, days: -1, hour: 16, minute: 30),
            subject: "Geography"
        )
        let tonightComputerScience = homework(
            "tonight-computer-science",
            title: "\(sharedPrefix) in the documented implementation (11R/CompSci-A/S)",
            due: due(now, days: 0, hour: 21, minute: 30),
            subject: "Computer Science",
            notes: "Synthetic brief: finish the evaluation, cite the evidence, and check the final section before submission."
        )
        let tomorrowMaths = homework(
            "tomorrow-maths",
            title: "Problem set 7: vectors, proof and careful mathematical communication",
            due: due(now, days: 1, hour: 17),
            subject: "Mathematics (Year 1)"
        )
        let doneEnglish = homework(
            "done-english",
            title: "Comparative paragraph final draft",
            due: due(now, days: 0, hour: 15),
            subject: "English Literature"
        )
        return ([overdueGeography, tonightComputerScience, tomorrowMaths, doneEnglish], ["done-english"])
    }

    func testRowUrgencyTruthfullyPrioritisesDoneOverdueDueSoonAndUpcoming() {
        let now = evidenceNow
        let past = now.addingTimeInterval(-60)
        let soon = now.addingTimeInterval(2 * 3600)
        let edge = now.addingTimeInterval(24 * 3600)
        let later = now.addingTimeInterval(24 * 3600 + 1)

        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: true, due: past, now: now), .done)
        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: false, due: past, now: now), .overdue)
        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: false, due: now, now: now), .dueSoon)
        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: false, due: soon, now: now), .dueSoon)
        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: false, due: edge, now: now), .dueSoon)
        XCTAssertEqual(HomeworkBoard.rowUrgency(isDone: false, due: later, now: now), .upcoming)
    }

    func testEmptyStatesTruthfullySeparateFilterEmptyAllCompleteAndNoWork() {
        XCTAssertEqual(
            HomeworkBoard.emptyState(visiblePendingCount: 0, totalPendingCount: 2, doneCount: 1, tonightOnly: true),
            .filterEmpty
        )
        XCTAssertEqual(
            HomeworkBoard.emptyState(visiblePendingCount: 0, totalPendingCount: 0, doneCount: 4, tonightOnly: false),
            .allComplete
        )
        XCTAssertEqual(
            HomeworkBoard.emptyState(visiblePendingCount: 0, totalPendingCount: 0, doneCount: 4, tonightOnly: true),
            .allComplete,
            "completion is still the truth even if the Tonight chip was left on"
        )
        XCTAssertEqual(
            HomeworkBoard.emptyState(visiblePendingCount: 0, totalPendingCount: 0, doneCount: 0, tonightOnly: false),
            .noWork
        )
        XCTAssertNil(
            HomeworkBoard.emptyState(visiblePendingCount: 1, totalPendingCount: 1, doneCount: 0, tonightOnly: true)
        )
    }

    func testWrappedRowsKeepMetadataAndCompletionWithTheirOwnRow() throws {
        let view = try homeworkViewSource()
        guard let titleStart = view.range(of: "Text(item.homeworkDisplayTitle)") else {
            return XCTFail("homework title missing")
        }
        let titleBlock = String(view[titleStart.lowerBound...].prefix(700))
        XCTAssertTrue(titleBlock.contains(".lineLimit(2)"), "long near-duplicate titles must not truncate identically")
        XCTAssertTrue(titleBlock.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertTrue(view.contains(".frame(maxWidth: .infinity, alignment: .leading)"),
                      "the metadata column owns the row width instead of crowding the due label")
        XCTAssertTrue(view.contains("HomeworkBoard.rowUrgency(isDone: isDone, due: item.start, now: now)"))
    }

    func testComposerStacksOnlyAtAccessibilityTypeSizes() throws {
        XCTAssertFalse(IslandHomeworkView.composerStacks(scale: DroppyUI.typeScale(for: .large)))
        XCTAssertFalse(IslandHomeworkView.composerStacks(scale: DroppyUI.typeScale(for: .xxLarge)))
        XCTAssertTrue(IslandHomeworkView.composerStacks(scale: DroppyUI.typeScale(for: .accessibility1)))
        XCTAssertTrue(IslandHomeworkView.composerStacks(scale: DroppyUI.typeScale(for: .accessibility3)))

        let view = try homeworkViewSource()
        XCTAssertTrue(view.contains("if Self.composerStacks()"), "the accessibility-size branch must be wired into the composer")
        XCTAssertTrue(view.contains(".frame(minHeight: 30)"), "the composer may grow with scaled type instead of clipping at 30 pt")
    }

    func testAssignmentBriefIsANativeKeyboardButtonRatherThanATapOnlyTextArea() throws {
        let view = try homeworkViewSource()
        XCTAssertTrue(view.contains("Button { toggleBrief(item) } label: {"),
                      "a row with a Canvas brief must be reachable and activated by keyboard focus")
        XCTAssertTrue(view.contains("titleAndDetail(item: item, subject: subject, isDone: isDone, showsBrief: showsBrief)"),
                      "the enabled and plain text states must share one identical title/metadata layout")
        XCTAssertFalse(view.contains(".onTapGesture { if hasBrief { toggleBrief(item) } }"),
                       "a tap-only text area is invisible to keyboard focus even when VoiceOver is offered a custom action")
    }

    func testCompactHomeworkActionsKeepRealHitTargetsAndReuseExistingActions() throws {
        let view = try homeworkViewSource()
        XCTAssertTrue(view.contains("L10n.s(\"Show all homework\")"), "the filter-empty exit should be visible")
        XCTAssertTrue(view.contains("setTonightFilter(false)"), "the exit reuses the existing filter semantics")
        XCTAssertTrue(view.contains(".frame(minHeight: 28)"), "compact controls need a real hit height")
        XCTAssertTrue(view.contains(".frame(width: 28, height: 28)"), "row completion/delete controls keep 28 pt hit frames")
    }

    /// Wiring invariants scan the whole split family rather than rewarding a
    /// single consolidated file.
    private func homeworkViewSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let views = root.appendingPathComponent("Sources/DroppyApp/Views")
        let base = views.appendingPathComponent("IslandHomeworkView.swift")
        let siblings = ((try? FileManager.default.contentsOfDirectory(at: views, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("IslandHomeworkView+") && $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try ([base] + siblings).map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    private func source(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    func testSyntheticHomeworkStatesRenderPassivelyOffscreen() async throws {
        let evidenceDirectory = ProcessInfo.processInfo.environment["DROPPY_HOMEWORK_EVIDENCE_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let now = evidenceNow
        let scanning = scanningFixtures(now: now)

        try await renderAndAssertPassive(
            name: "homework-scanning",
            items: scanning.items,
            completedIDs: scanning.done,
            tonightFilter: false,
            doneExpanded: true,
            now: now,
            evidenceDirectory: evidenceDirectory
        )

        let tomorrowMaths = scanning.items.first { $0.id == "tomorrow-maths" }!
        let doneTonight = scanning.items.first { $0.id == "tonight-computer-science" }!
        try await renderAndAssertPassive(
            name: "homework-filter-empty",
            items: [tomorrowMaths, doneTonight],
            completedIDs: [doneTonight.id],
            tonightFilter: true,
            doneExpanded: true,
            now: now,
            evidenceDirectory: evidenceDirectory
        )

        try await renderAndAssertPassive(
            name: "homework-all-complete",
            items: scanning.items,
            completedIDs: Set(scanning.items.map(\.id)),
            tonightFilter: false,
            doneExpanded: true,
            now: now,
            evidenceDirectory: evidenceDirectory
        )
    }

    @discardableResult
    private func renderAndAssertPassive(
        name: String,
        items: [CalendarEntry],
        completedIDs: Set<String>,
        tonightFilter: Bool,
        doneExpanded: Bool,
        now: Date,
        evidenceDirectory: URL?
    ) async throws -> NSBitmapImageRep {
        let (suiteName, defaults) = TestDefaults.make("HomeworkDetail-\(name)-\(UUID().uuidString)")
        let store = DroppyStore(defaults: defaults)
        let calendar = CalendarService()
        calendar.seedForPreview(items)
        let revision = RevisionService(source: RevisionSource(storagePaths: []))
        revision.seedForPreview([])
        for item in items where completedIDs.contains(item.id) {
            store.toggleHomeworkDone(item)
        }
        let island = IslandState()
        island.isExpanded = true

        let view = IslandHomeworkView(
            store: store,
            calendar: calendar,
            island: island,
            revision: revision,
            initialTonightFilter: tonightFilter,
            initialDoneExpanded: doneExpanded,
            fixedNow: now
        )
        .padding(14)
        .background(IslandBackground(finish: store.finish, cornerRadius: 24))

        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28)
        let (window, hosting) = hostOffscreen(view, size: size)
        let defaultsBefore = (defaults.persistentDomain(forName: suiteName) ?? [:]) as NSDictionary
        let completedBefore = store.completedHomework
        let localTasksBefore = store.localTasks
        let notesBefore = store.notes
        let interactionBefore = island.lastInteraction
        let editingBefore = island.isEditingText

        try await settle(hosting, in: window)
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds), "could not allocate bitmap for \(name)")
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        XCTAssertEqual(rep.size.width, size.width)
        XCTAssertEqual(rep.size.height, size.height)
        XCTAssertTrue(hasVisibleContent(rep), "\(name) rendered blank")

        XCTAssertEqual((defaults.persistentDomain(forName: suiteName) ?? [:]) as NSDictionary, defaultsBefore,
                       "passive rendering must not write preferences")
        XCTAssertEqual(store.completedHomework, completedBefore, "passive rendering must not toggle completion")
        XCTAssertEqual(store.localTasks, localTasksBefore, "passive rendering must not add or remove tasks")
        XCTAssertEqual(store.notes, notesBefore, "passive rendering must not touch notes")
        XCTAssertEqual(island.lastInteraction, interactionBefore, "passive rendering is not a user interaction")
        XCTAssertEqual(island.isEditingText, editingBefore, "passive rendering must not take text focus")
        XCTAssertEqual(calendar.homework.map(\.id), items.filter { $0.category == "canvas-homework" }.map(\.id),
                       "passive rendering must not reload or reshape injected homework")

        if let evidenceDirectory {
            try FileManager.default.createDirectory(at: evidenceDirectory, withIntermediateDirectories: true)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]), "could not encode \(name)")
            try png.write(to: evidenceDirectory.appendingPathComponent("\(name).png"), options: .atomic)
        }
        return rep
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(25))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func hasVisibleContent(_ rep: NSBitmapImageRep) -> Bool {
        guard let data = rep.bitmapData, rep.bytesPerRow > 0, rep.samplesPerPixel >= 3 else { return false }
        var litSamples = 0
        let rowStride = max(1, rep.pixelsHigh / 48)
        let columnStride = max(1, rep.pixelsWide / 64)
        for y in stride(from: 0, to: rep.pixelsHigh, by: rowStride) {
            for x in stride(from: 0, to: rep.pixelsWide, by: columnStride) {
                let offset = y * rep.bytesPerRow + x * rep.samplesPerPixel
                let brightness = Int(data[offset]) + Int(data[offset + 1]) + Int(data[offset + 2])
                if brightness > 36 { litSamples += 1 }
            }
        }
        return litSamples > 100
    }
}

extension HomeworkDetailUITests {
    /// A term's worth of assignments must not make the Homework page's first
    /// layout expensive; the list is the one island list built from a plain
    /// VStack inside its ScrollView.
    func testHomeworkPageBuildsThreeHundredAssignmentsInsideAFrameBudget() async throws {
        let now = evidenceNow
        var items: [CalendarEntry] = []
        for index in 0..<300 {
            items.append(homework("bulk-\(index)", title: "Assignment \(index) for the geography fieldwork",
                                  due: due(now, days: index % 9 + 1, hour: 17), subject: "Geography"))
        }
        let (_, defaults) = TestDefaults.make("HomeworkBulk-\(UUID().uuidString)")
        let store = DroppyStore(defaults: defaults)
        let calendar = CalendarService()
        calendar.seedForPreview(items)
        let revision = RevisionService(source: RevisionSource(storagePaths: []))
        revision.seedForPreview([])
        let view = IslandHomeworkView(store: store, calendar: calendar, island: IslandState(),
                                      revision: revision, fixedNow: now)
            .padding(14)
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28)

        // Warm the one-time SwiftUI/font/hosting machinery with an empty page
        // before timing the 300-row content. The regression this guards is
        // per-row layout cost, not whichever test happens to pay process-wide
        // first-render initialization while the host is busy.
        calendar.seedForPreview([])
        let (warmupWindow, warmupHosting) = hostOffscreen(view, size: size)
        warmupHosting.layoutSubtreeIfNeeded()
        warmupWindow.displayIfNeeded()
        warmupWindow.close()

        calendar.seedForPreview(items)
        let startCPU = PerfBudget.threadCPUMilliseconds()
        let (window, hosting) = hostOffscreen(view, size: size)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let elapsed = PerfBudget.threadCPUMilliseconds() - startCPU
        print(String(format: "HOMEWORK_BULK_LAYOUT_MS count=%d elapsed_cpu_ms=%.2f", items.count, elapsed))
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(50), "300 assignments must lay out inside a few frames")

        // The same page with no assignments isolates the page's own cost from
        // the per-row cost.
        calendar.seedForPreview([])
        let emptyStart = Date()
        let (emptyWindow, emptyHosting) = hostOffscreen(view, size: size)
        emptyHosting.layoutSubtreeIfNeeded()
        emptyWindow.displayIfNeeded()
        let emptyElapsed = Date().timeIntervalSince(emptyStart) * 1000
        print(String(format: "HOMEWORK_EMPTY_LAYOUT_MS elapsed_ms=%.2f", emptyElapsed))

        // A realistic term's worth, for the per-row marginal cost.
        calendar.seedForPreview(Array(items.prefix(50)))
        let fiftyStart = Date()
        let (fiftyWindow, fiftyHosting) = hostOffscreen(view, size: size)
        fiftyHosting.layoutSubtreeIfNeeded()
        fiftyWindow.displayIfNeeded()
        let fiftyElapsed = Date().timeIntervalSince(fiftyStart) * 1000
        print(String(format: "HOMEWORK_FIFTY_LAYOUT_MS elapsed_ms=%.2f", fiftyElapsed))
    }
}

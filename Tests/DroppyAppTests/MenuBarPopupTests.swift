import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Focused coverage for the menu popup's launcher/utility chrome. Rendering is
/// hosted far offscreen in invisible borderless windows: no activation, real
/// input, status item, permission prompt or user preference domain is involved.
@MainActor
final class MenuBarPopupTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var folders: [URL] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testLauncherHierarchyKeepsOrderAndUsesExplicitAccessibleControls() throws {
        let source = try popupSource()
        let bodyOrder = [
            source.range(of: "            header")?.lowerBound,
            source.range(of: "            preview")?.lowerBound,
            source.range(of: "            CommandCenterBoard(store: store, onBoardHeightChange:")?.lowerBound,
            source.range(of: "            dropRecipesRow")?.lowerBound,
            source.range(of: "            statsStrip")?.lowerBound,
            source.range(of: "            footer")?.lowerBound,
        ]
        let positions = bodyOrder.compactMap { $0 }
        XCTAssertEqual(positions.count, 6, "the popup body must keep its established sections")
        XCTAssertEqual(positions, positions.sorted(), "the established vertical section order is unchanged")

        guard let headerStart = source.range(of: "    private var header: some View"),
              let headerEnd = source.range(of: "    /// The live pill preview", range: headerStart.upperBound..<source.endIndex),
              let footerStart = source.range(of: "    private var footer: some View"),
              let footerEnd = source.range(of: "    private func utilityButton", range: footerStart.upperBound..<source.endIndex) else {
            XCTFail("header/footer source sections not found")
            return
        }
        let header = source[headerStart.lowerBound..<headerEnd.lowerBound]
        let footer = source[footerStart.lowerBound..<footerEnd.lowerBound]

        XCTAssertTrue(header.contains(#"Text(L10n.s("Open island"))"#),
                      "the primary launcher action is a labelled Open island control, not an ambiguous arrow")
        XCTAssertTrue(header.contains(".frame(minWidth: 74, minHeight: 30)"),
                      "the primary launcher action keeps a pointer-sized hit target")
        XCTAssertFalse(header.contains("onOpenSettings"),
                       "the secondary settings action is consolidated in the quieter utility row instead of duplicated in the header")

        let settingsIndex = footer.range(of: #"L10n.s("Settings…")"#)?.lowerBound
        let quitIndex = footer.range(of: #"L10n.s("Quit")"#)?.lowerBound
        XCTAssertNotNil(settingsIndex)
        XCTAssertNotNil(quitIndex)
        if let settingsIndex, let quitIndex {
            XCTAssertLessThan(settingsIndex, quitIndex, "Settings stays before Quit in the utility row")
        }

        XCTAssertTrue(source.contains(#".accessibilityLabel(L10n.s("Open island"))"#))
        XCTAssertTrue(source.contains(".accessibilityValue(noteText)"),
                      "the preview exposes the complete pinned note even when visually truncated")
        XCTAssertTrue(source.contains(#".accessibilityLabel(L10n.s("System status"))"#))
        XCTAssertTrue(source.contains("DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: dynamicTypeSize))"),
                      "the stats strip must split battery/CPU and memory rows at accessibility type sizes")
        XCTAssertFalse(source.contains(".frame(height: 22)"),
                       "a fixed 22 pt strip clips scaled battery, CPU and memory text")
        XCTAssertTrue(source.contains(#"accessibilityLabel: L10n.s("Open settings")"#))
        XCTAssertTrue(source.contains(#"accessibilityLabel: L10n.s("Quit Droppy Local")"#))
        XCTAssertTrue(source.contains(".lineLimit(2)"),
                      "long pinned notes receive a second line instead of collapsing to a few words")
        XCTAssertTrue(source.contains(".frame(minHeight: 28)"),
                      "secondary utility actions keep a pointer-sized hit target")
        XCTAssertTrue(source.contains("DroppyUI.bodyFont"),
                      "launcher/status/utility chrome uses the shared native type scale")
    }

    func testLocalizedAccessibilityStatusEntriesExist() {
        XCTAssertEqual(L10n.catalog["System status"]?["en"], "System status")
        XCTAssertEqual(L10n.catalog["System status"]?["pt-PT"], "Estado do sistema")
        XCTAssertEqual(L10n.catalog["Memory %@"]?["en"], "Memory %@")
        XCTAssertEqual(L10n.catalog["Memory %@"]?["pt-PT"], "Memória %@")
    }

    func testLongPinnedNoteReceivesAdditionalVerticalSpace() throws {
        let shortFixture = makeFixture(note: "Review the geography case study")
        let longFixture = makeFixture(note: "Finish the extended geography case-study revision plan, package the final fieldwork notes, and bring the printed comparison tables before tomorrow morning")
        let counter = LockedCounter()

        let shortView = makeView(fixture: shortFixture, counter: counter)
        let longView = makeView(fixture: longFixture, counter: counter)
        let shortHeight = hostAndMeasureFittingHeight(shortView)
        let longHeight = hostAndMeasureFittingHeight(longView)
        let difference = longHeight - shortHeight

        XCTAssertGreaterThan(difference, 4, "a long pinned note should grow beyond one line")
        XCTAssertLessThan(difference, 30, "the two-line cap keeps the popup compact")
        XCTAssertEqual(counter.count, 0, "measuring a render must not fire any action")
    }

    func testRenderInDarkAndLightHostAppearancesHasNoActionSettingOrFilesystemSideEffects() throws {
        for appearance in [NSAppearance(named: .darkAqua), NSAppearance(named: .aqua)].compactMap({ $0 }) {
            let fixture = makeFixture(note: "Finish the extended geography case-study revision plan, package the final fieldwork notes, and bring the printed comparison tables before tomorrow morning")
            let counter = LockedCounter()
            let fsProbe = LockedCounter()
            let view = makeView(fixture: fixture, counter: counter)
            let before = NSDictionary(dictionary: fixture.defaults.dictionaryRepresentation(), copyItems: true)

            DropRecipeFS.setAccessProbe { _ in fsProbe.inc() }
            let (_, host) = host(view, appearance: appearance)
            settle(host, passes: 5)
            DropRecipeFS.setAccessProbe(nil)

            let representation = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: representation)
            XCTAssertGreaterThan(representation.size.width, 0)
            XCTAssertGreaterThan(representation.size.height, 0)
            XCTAssertEqual(counter.count, 0, "host appearance \(appearance.name.rawValue): rendering must not open the island, settings, recipes or quit")
            XCTAssertEqual(fsProbe.count, 0, "host appearance \(appearance.name.rawValue): rendering must not perform Drop Recipes filesystem checks")
            XCTAssertTrue(before.isEqual(to: fixture.defaults.dictionaryRepresentation()),
                          "host appearance \(appearance.name.rawValue): rendering must not write any setting")
        }
    }

    private struct Fixture {
        let defaults: UserDefaults
        let store: DroppyStore
        let displays: DisplaySummary
        let recipeStore: DropRecipeStore
        let recipeSession: DropRecipeSession
        let shortcuts: ShortcutCenter
        let stats: SystemStatsService
        let board: CommandCenterModel
    }

    private func makeFixture(note noteText: String) -> Fixture {
        let (domainName, defaults) = TestDefaults.make("MenuBarPopupTests.\(UUID().uuidString)")
        _ = domainName
        let store = DroppyStore(defaults: defaults)
        let note = IslandNote(text: noteText, isImportant: true, sortIndex: 0)
        store.notes = [note]
        store.pinnedNoteID = note.id

        let displays = DisplaySummary()
        displays.count = 1

        let stats = SystemStatsService(
            batteryReader: { BatterySnapshot(hasBattery: true, level: 82, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 34) },
            cpuReader: { 0.12 },
            memoryReader: { MemorySnapshot(usedBytes: 11_180_000_000, totalBytes: 17_179_869_184) },
            startPolling: false
        )

        let recipeStore = DropRecipeStore(defaults: defaults)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MenuBarPopupTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        let historyStore = DropRecipeHistoryStore(fileURL: folder.appendingPathComponent("recent-batches.json"))
        let recipeSession = DropRecipeSession(
            store: recipeStore,
            historyStore: historyStore,
            pickDestination: { _ in nil },
            pickInputFiles: { [] },
            revealOutputs: { _ in }
        )

        return Fixture(
            defaults: defaults,
            store: store,
            displays: displays,
            recipeStore: recipeStore,
            recipeSession: recipeSession,
            shortcuts: ShortcutCenter(defaults: defaults),
            stats: stats,
            board: CommandCenterModel(defaults: defaults)
        )
    }

    private func makeView(fixture: Fixture, counter: LockedCounter) -> MenuBarPopupView {
        MenuBarPopupView(
            store: fixture.store,
            displays: fixture.displays,
            recipeStore: fixture.recipeStore,
            recipeSession: fixture.recipeSession,
            shortcuts: fixture.shortcuts,
            stats: fixture.stats,
            commandCenterModel: fixture.board,
            presentation: CommandCenterPresentation(),
            onShowNotch: { counter.inc() },
            onQuit: { counter.inc() },
            onOpenSettings: { counter.inc() },
            onOpenDropRecipes: { counter.inc() }
        )
    }

    @discardableResult
    private func hostAndMeasureFittingHeight(_ view: MenuBarPopupView) -> CGFloat {
        let (window, host) = host(view, appearance: NSAppearance(named: .darkAqua))
        settle(host, passes: 2)
        let fitting = host.fittingSize
        let height = ceil(fitting.height.isFinite && fitting.height > 1 ? fitting.height : 640)
        host.frame = NSRect(origin: .zero, size: CGSize(width: 360, height: height))
        window.setFrame(NSRect(x: -30000, y: -30000, width: 360, height: height), display: false)
        settle(host, passes: 4)
        return height
    }

    private func host<V: View>(_ view: V, appearance: NSAppearance?) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 360, height: 640)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: 360, height: 640),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = appearance
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func settle(_ host: NSView, passes: Int) {
        for _ in 0..<passes {
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            host.layoutSubtreeIfNeeded()
            host.window?.displayIfNeeded()
        }
    }

    private func popupSource() throws -> String {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while directory.path != "/" {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/MenuBarPopupView.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let views = directory.appendingPathComponent("Sources/DroppyApp/Views")
                let parts = ([candidate] + ((try? FileManager.default.contentsOfDirectory(at: views, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix("MenuBarPopupView+") && $0.pathExtension == "swift" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent })
                return try parts.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTFail("MenuBarPopupView source not found above \(#filePath)")
        return ""
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func inc() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

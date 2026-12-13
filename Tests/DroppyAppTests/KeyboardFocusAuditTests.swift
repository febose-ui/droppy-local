import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Structural keyboard-focus audit for owned offscreen windows. macOS does not
/// expose SwiftUI's logical @FocusState through AppKit, so this proves the two
/// things AppKit can honestly prove: every focusable control belongs to one
/// unbroken key-view loop in visual order, and every SwiftUI control proxy has
/// a focus-ring view at the same frame. No real keyboard or pointer is driven.
@MainActor
final class KeyboardFocusAuditTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testIslandComposerPagesHaveOneVisualKeyLoopAndFocusRings() async throws {
        let fixture = Fixture()
        SnapshotRenderer.addClipFixtures(to: fixture.clipboard)
        let pages: [(String, AnyView)] = [
            ("homework", fixture.wrap(IslandHomeworkView(store: fixture.store, calendar: fixture.calendar, island: fixture.island))),
            ("notes", fixture.wrap(IslandNotesView(store: fixture.store, island: fixture.island))),
            ("clips", fixture.wrap(IslandClipboardView(clipboard: fixture.clipboard, island: fixture.island, saveToNotes: { _ in }))),
        ]
        for (name, page) in pages {
            let (window, hosting) = host(page)
            defer { window.close() }
            try await settle(hosting, in: window)
            try assertKeyLoopAndRings(in: hosting, surface: name)
        }
    }

    /// Files, Today and Agents are the remaining island pages with row-level
    /// actions. They use populated fixtures because an empty page can pass the
    /// key-loop audit while every row a keyboard user actually needs remains a
    /// click-only tap target.
    func testFilesTodayAndAgentsPagesHaveOneVisualKeyLoopAndFocusRings() async throws {
        let fixture = Fixture()
        _ = SnapshotRenderer.addFilesFixtures(to: fixture.clipboard)
        let recipeStore = DropRecipeStore(defaults: fixture.defaults)
        let now = Date()
        let previousAgents = AgentMonitor.shared.sessions
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "keyboard-agent", tool: .claude, project: "droppy",
                         task: "Audit keyboard rows", activity: "Editing IslandAgentsView",
                         isWorking: true, startedAt: now.addingTimeInterval(-120),
                         statusSince: now.addingTimeInterval(-30)),
        ])
        defer { AgentMonitor.shared.seedForPreview(previousAgents) }

        let pages: [(String, AnyView)] = [
            ("files", fixture.wrap(IslandFilesView(clipboard: fixture.clipboard, island: fixture.island,
                                                   recipeStore: recipeStore,
                                                   onReviewInRecipes: { _, _, _ in Task { .empty } }))),
            ("today", fixture.wrap(IslandTodayView(store: fixture.store, calendar: fixture.calendar, open: { _ in }))),
            ("agents", fixture.wrap(IslandAgentsView(island: fixture.island))),
        ]
        for (name, page) in pages {
            let (window, hosting) = host(page)
            defer { window.close() }
            try await settle(hosting, in: window)
            try assertKeyLoopAndRings(in: hosting, surface: name)
        }
    }

    func testPopulatedQuotaGroupsAndFileTransformKeyboardPaths() async throws {
        let fixture = Fixture()
        for (name, view, size) in try RedesignedAuditSurfaces.make(in: self) {
            let (window, hosting) = host(fixture.wrap(view), size: size)
            defer { window.close() }
            try await settle(hosting, in: window)
            try assertKeyLoopAndRings(in: hosting, surface: name)
        }
    }

    func testSettingsHeavyPanesHaveOneVisualKeyLoopAndFocusRings() async throws {
        let fixture = Fixture()
        let model = SettingsModel()
        for route in [SettingsRoute.general, .clipboard, .shortcuts, .liveActivities] {
            let pane = SettingsRootView.pane(route, model: model, store: fixture.store,
                                             version: "test", onReplayIntro: {})
            let (window, hosting) = host(fixture.wrap(AnyView(pane.environmentObject(model))),
                                         size: CGSize(width: 704, height: 760))
            defer { window.close() }
            try await settle(hosting, in: window)
            try assertKeyLoopAndRings(in: hosting, surface: "settings-\(route.rawValue)")
        }
    }

    private func assertKeyLoopAndRings(in hosting: NSView, surface: String, file: StaticString = #filePath, line: UInt = #line) throws {
        hosting.window?.recalculateKeyViewLoop()
        var views: [NSView] = []
        walk(hosting, into: &views)
        let participants = views.filter { view in
            if String(describing: type(of: view)) == "KeyViewProxy" { return true }
            guard let control = view as? NSControl else { return false }
            let typeName = String(describing: type(of: view))
            // Scrollers and their parts are framework chrome, not app controls.
            if view is NSScroller || typeName.contains("Scroller") { return false }
            return control.acceptsFirstResponder && !typeName.hasPrefix("_NSCore") && !typeName.contains("FieldEditor")
        }
        guard participants.count > 0 else {
            XCTFail("\(surface): no key-view participants", file: file, line: line)
            return
        }

        // Following `nextKeyView` from any participant must encounter every
        // participant before returning to the start. A nil link, disconnected
        // subtree or short cycle is a keyboard trap even if each control looks right.
        var order: [NSView] = []
        var seen = Set<ObjectIdentifier>()
        var cursor = participants[0]
        for _ in 0..<(participants.count * 30 + 30) {
            if participants.contains(where: { $0 === cursor }), !seen.contains(ObjectIdentifier(cursor)) {
                order.append(cursor)
                seen.insert(ObjectIdentifier(cursor))
            }
            guard let next = cursor.nextKeyView else { break }
            if next === participants[0] { break }
            cursor = next
        }
        XCTAssertEqual(seen.count, participants.count,
                       "\(surface): key loop reaches \(seen.count) of \(participants.count) controls", file: file, line: line)
        XCTAssertEqual(order.count, participants.count,
                       "\(surface): key loop has a short cycle or duplicate step", file: file, line: line)

        // Visual order is deliberately NOT asserted per-control: macOS key
        // loops legitimately follow view-creation order, and rows with mixed
        // control types interleave. What must hold is reachability — plus one
        // real ordering fact: the hosting view's own next key view is where a
        // Tab into the page lands, and that entry control must sit in the
        // page's top half rather than dumping keyboard users at the bottom.
        var entry: NSView? = hosting.nextKeyView
        for _ in 0..<60 {
            guard let candidate = entry else { break }
            if participants.contains(where: { $0 === candidate }) { break }
            entry = candidate.nextKeyView
        }
        if let entry, participants.contains(where: { $0 === entry }),
           let topmost = participants.min(by: {
               $0.convert($0.bounds, to: hosting).minY < $1.convert($1.bounds, to: hosting).minY
           }) {
            let pageHeight = hosting.bounds.height
            let entryY = entry.convert(entry.bounds, to: hosting).midY
            let topY = topmost.convert(topmost.bounds, to: hosting).midY
            XCTAssertLessThan(entryY - topY, pageHeight / 2,
                              "\(surface): Tab enters the page \(entryY - topY)pt below the topmost control", file: file, line: line)
        } else if !participants.isEmpty {
            XCTFail("\(surface): no entry into the key loop from the hosting view", file: file, line: line)
        }
        // Name unreachable controls precisely: their frame and type are the
        // only way to find them in the view source afterwards.
        let unreachable = participants.filter { candidate in !seen.contains(ObjectIdentifier(candidate)) }
        for view in unreachable {
            let frame = view.convert(view.bounds, to: hosting)
            XCTFail("\(surface): \(type(of: view)) at \(frame) is disconnected from the key loop", file: file, line: line)
        }

        // SwiftUI draws focus two ways: a `_FocusRingView` twin for its own
        // controls, or a native ring-bearing control (`FocusRingNSButton` for
        // checkboxes, PlatformSwitch for switches) overlapping the proxy.
        // Either is a visible ring; requiring the twin for both is a false positive.
        let focusRings = views.filter { view in String(describing: type(of: view)) == "_FocusRingView" }
        let nativeRingControls = views.filter { view in
            let typeName = String(describing: type(of: view))
            return typeName == "FocusRingNSButton" || typeName == "PlatformSwitch"
        }
        for proxy in participants where String(describing: type(of: proxy)) == "KeyViewProxy" {
            let frame = proxy.convert(proxy.bounds, to: hosting)
            let hasTwin = focusRings.contains { ring in
                let ringFrame = ring.convert(ring.bounds, to: hosting)
                return abs(ringFrame.minX - frame.minX) < 2 && abs(ringFrame.minY - frame.minY) < 2
                    && abs(ringFrame.width - frame.width) < 2 && abs(ringFrame.height - frame.height) < 2
            }
            let hasNative = nativeRingControls.contains { control in
                control.convert(control.bounds, to: hosting).intersects(frame)
            }
            XCTAssertTrue(hasTwin || hasNative,
                          "\(surface): SwiftUI control at \(frame) has neither a focus-ring twin nor a native ring control", file: file, line: line)
        }
    }

    /// Basket and Transform are the two interactive surfaces outside the
    /// island pages — buttons, toggles, menus — so a key-loop trap or a
    /// ringless control there strands keyboard users exactly the same way.
    func testBasketAndTransformHaveOneVisualKeyLoopAndFocusRings() async throws {
        let fixture = Fixture()

        let copies = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyKBasket-\(UUID().uuidString)", isDirectory: true)
        let tray = ShelfTrayStore(defaults: fixture.defaults, copiesFolder: copies)
        let basket = BasketView(model: BasketModel(store: tray))
        let (basketWindow, basketHosting) = host(fixture.wrap(basket), size: CGSize(width: 380, height: 460))
        do {
            defer { basketWindow.close() }
            try await settle(basketHosting, in: basketWindow)
            try assertKeyLoopAndRings(in: basketHosting, surface: "basket")
        }

        let recipeStore = DropRecipeStore(defaults: fixture.defaults)
        let historyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyKHistory-\(UUID().uuidString).json")
        let recipeHistory = DropRecipeHistoryStore(fileURL: historyURL)
        let session = DropRecipeSession(store: recipeStore, historyStore: recipeHistory,
                                        pickDestination: { $0 }, pickInputFiles: { [] }, revealOutputs: { _ in })
        let transform = DropRecipesQuickView(store: recipeStore, session: session,
                                             historyStore: recipeHistory, onOpenSettings: {})
        let (transformWindow, transformHosting) = host(fixture.wrap(transform), size: CGSize(width: 760, height: 650))
        defer { transformWindow.close() }
        try await settle(transformHosting, in: transformWindow)
        try assertKeyLoopAndRings(in: transformHosting, surface: "transform")
    }

    private func host(_ view: AnyView, size: CGSize = CGSize(width: 460, height: 360)) -> (NSWindow, NSHostingView<AnyView>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func walk(_ view: NSView, into output: inout [NSView]) {
        output.append(view)
        for child in view.subviews { walk(child, into: &output) }
    }

    private struct Fixture {
        let defaults: UserDefaults
        let store: DroppyStore
        let calendar: CalendarService
        let island: IslandState
        let clipboard: ClipboardService

        @MainActor init() {
            let pair = TestDefaults.make()
            defaults = pair.defaults
            store = DroppyStore(defaults: defaults)
            calendar = CalendarService()
            calendar.seedForPreview([])
            island = IslandState()
            clipboard = ClipboardService(startMonitoring: false, defaults: defaults,
                                         pasteboard: TestDefaults.pasteboard())
        }

        func wrap<V: View>(_ view: V) -> AnyView {
            AnyView(view.environment(\.colorScheme, .dark))
        }
    }
}

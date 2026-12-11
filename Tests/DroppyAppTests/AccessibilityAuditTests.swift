import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import DroppyApp

/// Hosted accessibility audit. These windows are borderless and far offscreen;
/// the test walks AppKit/SwiftUI's accessibility tree and fails controls whose
/// action is conveyed only by a glyph, colour or position.
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    @MainActor private static var didFinishLaunching = false
    @MainActor private static var sharedHost: (window: NSWindow, hosting: NSHostingView<AnyView>)?

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// Hosts every island page, Basket, Transform and every Settings pane in
    /// turn and walks the real self-pid accessibility hierarchy. This is one
    /// test deliberately: XCTest drains autorelease pools between test methods,
    /// and doing so while HIServices still holds elements for a just-replaced
    /// SwiftUI tree is itself unstable. One continuous audit keeps the harness
    /// from turning that implementation detail into a flaky test.
    func testEverySurfaceExposesLabelsForEveryControl() async throws {
        let fixture = Fixture()
        var failures: [String] = []

        let loadingCalendar = CalendarService()
        loadingCalendar.seedForPreview([], isLoading: true, hasLoadedRange: false)
        let deniedCalendar = CalendarService()
        deniedCalendar.seedForPreview([], accessDenied: true)

        let islandPages: [(String, AnyView)] = [
            ("usage", fixture.wrap(IslandUsageView(island: fixture.island, previewReport: .empty(window: .today)))),
            ("today", fixture.wrap(IslandTodayView(store: fixture.store, calendar: fixture.calendar, open: { _ in }))),
            ("homework", fixture.wrap(IslandHomeworkView(store: fixture.store, calendar: fixture.calendar, island: fixture.island))),
            ("homework-loading", fixture.wrap(IslandHomeworkView(store: fixture.store, calendar: loadingCalendar, island: fixture.island))),
            ("homework-permission", fixture.wrap(IslandHomeworkView(store: fixture.store, calendar: deniedCalendar, island: fixture.island))),
            ("clips-history-recovery", fixture.wrap(ClipboardHistoryRecoveryState(retry: {}))),
            ("notes", fixture.wrap(IslandNotesView(store: fixture.store, island: fixture.island))),
            ("files", fixture.wrap(IslandFilesView(clipboard: fixture.clipboard, island: fixture.island, recipeStore: fixture.recipeStore))),
            ("clips", fixture.wrap(IslandClipboardView(clipboard: fixture.clipboard, island: fixture.island, saveToNotes: { _ in }))),
            ("agents", fixture.wrap(IslandAgentsView(island: fixture.island))),
            ("shelf-music", fixture.wrap(ShelfMusicPage(accent: DroppyUI.accent))),
        ]
        for (name, view) in islandPages {
            failures += await audit(view, named: name)
        }

        // The compact pill is the one surface always on screen, so it is
        // audited like any island page. Two seeded working agents exercise
        // the busiest wing (orbs, working count, switch-to-app button); the
        // singletons otherwise sit at their empty states, which still render
        // the clock and notes wings.
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "ax-a", tool: .claude, project: "droppy", task: "Audit the pill",
                         activity: "Editing tests", isWorking: true,
                         startedAt: Date().addingTimeInterval(-300), statusSince: Date().addingTimeInterval(-60)),
            AgentSession(id: "ax-b", tool: .codex, project: "droppy", task: "Write fixtures",
                         activity: "Running tests", isWorking: true,
                         startedAt: Date().addingTimeInterval(-200), statusSince: Date().addingTimeInterval(-40)),
        ])
        let pillGeometry = NotchDetector.geometry()
        let pill = IslandCompactPill(store: fixture.store, geometry: pillGeometry,
                                     onExpand: { _ in }, onOpenNotes: {})
        failures += await audit(fixture.wrap(pill), named: "compact-pill", size: CGSize(width: 640, height: 44))
        AgentMonitor.shared.seedForPreview([])

        let copies = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyAXBasket-\(UUID().uuidString)", isDirectory: true)
        let tray = ShelfTrayStore(defaults: fixture.defaults, copiesFolder: copies)
        let basket = BasketModel(store: tray)
        failures += await audit(fixture.wrap(BasketView(model: basket)), named: "basket", size: CGSize(width: 380, height: 460))

        let recipeSession = DropRecipeSession(store: fixture.recipeStore, historyStore: fixture.recipeHistory,
                                              pickDestination: { $0 }, pickInputFiles: { [] }, revealOutputs: { _ in })
        let transform = DropRecipesQuickView(store: fixture.recipeStore, session: recipeSession,
                                             historyStore: fixture.recipeHistory, onOpenSettings: {})
        failures += await audit(fixture.wrap(transform), named: "transform", size: CGSize(width: 760, height: 650))

        let model = SettingsModel()
        for route in SettingsRoute.allCases {
            let pane = SettingsRootView.pane(route, model: model, store: fixture.store,
                                             version: "test", onReplayIntro: {})
            failures += await audit(fixture.wrap(AnyView(pane.environmentObject(model))), named: "settings-\(route.rawValue)",
                                    size: CGSize(width: 704, height: 760))
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private func audit(_ view: AnyView, named name: String,
                       size: CGSize = CGSize(width: 460, height: 360)) async -> [String] {
        let (window, hosting) = host(view, size: size)
        window.title = "AXAudit-\(name)"
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        // AX materialization is asynchronous through the window server and
        // lags badly under host load; a fixed settle is what made the audit
        // flaky. Poll until the window exists in the tree or the budget runs
        // out — a genuinely broken surface still fails, a slow one doesn't.
        func pollForAXWindow(budget: Int) async {
            for _ in 0..<budget {
                let app = AXUIElementCreateApplication(getpid())
                if !axChildren(app, attribute: kAXWindowsAttribute).isEmpty { return }
                try? await Task.sleep(for: .milliseconds(50))
                hosting.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }
        await pollForAXWindow(budget: 60)
        var issues = controlIssues(in: hosting, surface: name)
        if issues.contains(where: { $0.contains("no AX windows materialized") }) {
            // A busy host can still miss the first budget; retry once before
            // calling the surface genuinely inaccessible. The AX server lagged
            // several seconds behind under a loaded host, so the retry is long
            // enough to ride that out; it only runs when windows are missing.
            await pollForAXWindow(budget: 120)
            issues = controlIssues(in: hosting, surface: name)
        }
        // A window can answer before its contents are in the tree. An empty walk
        // is ambiguous under load, so give it a few more seconds before the
        // audit calls it vacuous; a genuinely empty surface still fails.
        for _ in 0..<30 where issues.contains(where: { $0.contains("materialized") }) {
            try? await Task.sleep(for: .milliseconds(100))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            issues = controlIssues(in: hosting, surface: name)
        }
        // Reuse one window and order it out before replacing the fixture. The
        // crash this avoids is not window teardown itself: the Notes page used
        // to nest a collapse gesture into even its idle render, which made
        // SwiftUI's gesture type deep enough to overflow the hosted layout.
        window.orderOut(nil)
        try? await Task.sleep(for: .milliseconds(15))
        return issues
    }

    private func host(_ view: AnyView, size: CGSize) -> (NSWindow, NSHostingView<AnyView>) {
        if let shared = Self.sharedHost {
            shared.hosting.rootView = view
            shared.hosting.frame = NSRect(origin: .zero, size: size)
            shared.window.setFrame(NSRect(x: -30000, y: -30000, width: size.width, height: size.height), display: false)
            shared.window.orderFrontRegardless()
            return shared
        }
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
        Self.sharedHost = (window, hosting)
        return (window, hosting)
    }

    private func controlIssues(in root: NSView, surface: String) -> [String] {
        // SwiftUI deliberately does not materialise its accessibility tree for
        // an in-process `accessibilityChildren()` walk. Querying the test
        // process through its own pid is the same HIServices path VoiceOver and
        // XCUITest use; self-inspection does not require the owner's TCC grant.
        if !Self.didFinishLaunching {
            NSApplication.shared.finishLaunching()
            Self.didFinishLaunching = true
        }
        guard AXIsProcessTrusted() else {
            return ["\(surface): self-pid accessibility query is unavailable"]
        }
        guard let window = root.window else {
            return ["\(surface): hosted view has no window"]
        }
        let app = AXUIElementCreateApplication(getpid())
        let windows = axChildren(app, attribute: kAXWindowsAttribute)
        guard !windows.isEmpty else {
            return ["\(surface): no AX windows materialized"]
        }
        let wantedTitle = window.title
        let axWindow = windows.first(where: { axString($0, kAXTitleAttribute) == wantedTitle }) ?? windows[0]
        var controlCount = 0
        var staticTextCount = 0
        var issues: [String] = []
        let controlledRoles: Set<String> = [
            "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider",
            "AXIncrementor", "AXTextField", "AXComboBox", "AXSwitch", "AXMenuButton",
        ]

        func walk(_ element: AXUIElement, path: [String], depth: Int) {
            guard depth < 80 else { return }
            let role = axString(element, kAXRoleAttribute)
            let title = axString(element, kAXTitleAttribute)
            let description = axString(element, kAXDescriptionAttribute)
            let value = axValueText(element)
            let label = [title, description].first { !$0.isEmpty } ?? ""
            let node = (path + [role]).suffix(4).joined(separator: " > ")
            if role == "AXStaticText", !value.isEmpty { staticTextCount += 1 }
            // Scroll bars and steppers expose their own unlabeled implementation
            // buttons. They are AppKit chrome, not a Droppy control; the audit
            // still examines the parent stepper/scroll area itself.
            let implementationChrome = path.contains("AXScrollBar") || path.contains("AXIncrementor")
            if controlledRoles.contains(role), !implementationChrome {
                controlCount += 1
                if label.isEmpty && value.isEmpty {
                    issues.append("\(surface): unlabeled \(role) at \(node)")
                }
            }
            if role == "AXRow", label.isEmpty, value.isEmpty, !containsStaticText(element, depth: 0) {
                issues.append("\(surface): row without text or value at \(node)")
            }
            for child in axChildren(element) {
                walk(child, path: path + [role], depth: depth + 1)
            }
        }

        func containsStaticText(_ element: AXUIElement, depth: Int) -> Bool {
            guard depth < 12 else { return false }
            let role = axString(element, kAXRoleAttribute)
            if role == "AXStaticText", !axValueText(element).isEmpty { return true }
            return axChildren(element).contains { containsStaticText($0, depth: depth + 1) }
        }

        walk(axWindow, path: [], depth: 0)
        print("AX_AUDIT surface=\(surface) controls=\(controlCount) text=\(staticTextCount) issues=\(issues.count)")
        if controlCount == 0 && staticTextCount == 0 {
            issues.append("\(surface): no controls or text materialized; audit would be vacuous")
        }
        return Array(Set(issues)).sorted()
    }

    private func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func axChildren(_ element: AXUIElement, attribute: String = kAXChildrenAttribute) -> [AXUIElement] {
        axValue(element, attribute) as? [AXUIElement] ?? []
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String {
        (axValue(element, attribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func axValueText(_ element: AXUIElement) -> String {
        switch axValue(element, kAXValueAttribute) {
        case let text as String: text.trimmingCharacters(in: .whitespacesAndNewlines)
        case let number as NSNumber: number.stringValue
        case let attributed as NSAttributedString: attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
        default: ""
        }
    }

    private struct Fixture {
        let defaults: UserDefaults
        let store: DroppyStore
        let calendar: CalendarService
        let island: IslandState
        let clipboard: ClipboardService
        let recipeStore: DropRecipeStore
        let recipeHistory: DropRecipeHistoryStore

        @MainActor init() {
            let pair = TestDefaults.make()
            defaults = pair.defaults
            store = DroppyStore(defaults: defaults)
            calendar = CalendarService()
            calendar.seedForPreview([])
            island = IslandState()
            clipboard = ClipboardService(startMonitoring: false, defaults: defaults,
                                         pasteboard: TestDefaults.pasteboard())
            recipeStore = DropRecipeStore(defaults: defaults)
            let historyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyAXHistory-\(UUID().uuidString).json")
            recipeHistory = DropRecipeHistoryStore(fileURL: historyURL)
        }

        func wrap<V: View>(_ view: V) -> AnyView {
            AnyView(view.environment(\.colorScheme, .dark))
        }
    }
}

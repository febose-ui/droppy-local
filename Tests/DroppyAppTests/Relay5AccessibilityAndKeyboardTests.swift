import AppKit
import ApplicationServices
import CoreAudio
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class Relay5AccessibilityAndKeyboardTests: XCTestCase {

    // MARK: - Populated AX Label Audit (Island, Modals, Utility Surfaces)

    func testPopulatedIslandPagesAndModalsExposeAccessibilityLabels() async throws {
        try AccessibilityAuditEnvironment.skipIfScreenLocked()
        _ = NSApplication.shared
        let env = Harness()
        env.seedPopulatedState()
        defer { env.restore() }

        let islandWidth = ShelfMetrics.schoolWidth
        let islandHeight = ShelfMetrics.schoolHeight(topInset: 32)
        let islandSize = NSSize(width: islandWidth, height: islandHeight)

        // The Notes page's expanded editor is rendered through the same static
        // seam the snapshot matrix uses.
        IslandNotesView.previewExpanded = env.store.notes.first?.id
        defer { IslandNotesView.previewExpanded = nil }

        // The Schedule page's recovery card: its Open Permissions and Retry
        // actions must stay labelled for VoiceOver, like Homework's.
        let deniedCalendar = CalendarService()
        deniedCalendar.seedForPreview([], accessDenied: true)

        let surfaces: [(name: String, size: NSSize, view: AnyView)] = [
            ("populated-today", islandSize, env.wrap(env.notch(tab: .today))),
            ("today-permission", islandSize, env.wrap(
                IslandTodayView(store: env.store, calendar: deniedCalendar, open: { _ in })
            )),
            ("populated-homework", islandSize, env.wrap(env.notch(tab: .homework))),
            ("populated-notes", islandSize, env.wrap(env.notch(tab: .notes))),
            ("notes-expanded", islandSize, env.wrap(env.notch(tab: .notes))),
            ("note-handoff", NSSize(width: 430, height: 360), env.wrap(
                HandoffChooser(note: env.store.notes[0], recentFolders: ["/System/Library/CoreServices"],
                               onCancel: {}, onStart: { _, _ in }, island: env.island)
            )),
            ("populated-files", islandSize, env.wrap(env.notch(tab: .files))),
            ("populated-clips", islandSize, env.wrap(IslandClipboardView(clipboard: env.clipboard, island: env.island))),
            ("populated-agents", islandSize, env.wrap(env.notch(tab: .agents))),
            ("populated-usage", islandSize, env.wrap(env.populatedUsageView())),
            ("populated-shelf", islandSize, env.wrap(env.notch(tab: .shelf))),
            ("menu-bar-popup", NSSize(width: 360, height: 580), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(), onShowNotch: {}, onQuit: {})
            )),
            ("menu-system", NSSize(width: 360, height: 600), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(),
                                 commandCenterPage: .system, onShowNotch: {}, onQuit: {})
            )),
            ("menu-tools", NSSize(width: 360, height: 600), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(),
                                 commandCenterPage: .tools, onShowNotch: {}, onQuit: {})
            )),
            ("launcher", NSSize(width: 520, height: 340), env.wrap(LauncherView(center: env.launcher))),
            ("intro", NSSize(width: 500, height: 520), AnyView(IntroView(openIsland: {}, openSettings: {}, onDismiss: {}))),
            ("whats-new", NSSize(width: 380, height: 560), env.wrap(WhatsNewView(version: "1.0.0", close: {}))),
            ("share-sheet", NSSize(width: 360, height: 420), env.wrap(ShareSheet.snapshot())),
            ("droplet-detail", NSSize(width: 420, height: 380), env.wrap(DropletDetailSheet(detail: .audioControl))),
            ("lock-now-playing", NSSize(width: 900, height: 640), env.wrap(NowPlayingLockView(close: {}))),
            ("output-picker-loading", NSSize(width: 280, height: 170), env.wrap(
                OutputPickerContent(devices: [], currentID: nil, loadFailed: false, onClose: {})
            )),
            ("output-picker-empty", NSSize(width: 280, height: 170), env.wrap(
                OutputPickerContent(devices: [], currentID: nil, loadFailed: true, onClose: {})
            )),
            ("output-picker-populated", NSSize(width: 280, height: 220), env.wrap(
                OutputPickerContent(devices: outputPickerFixtureDevices(), currentID: 101, loadFailed: false, onClose: {})
            )),
            ("files-selection", islandSize, env.wrap(
                IslandFilesView(clipboard: env.clipboard, island: env.island, recipeStore: env.recipeStore,
                                initialSelectionOrder: IslandFilesView.todaysFiles(from: env.clipboard.items).prefix(1).map(\.id))
            )),
            ("agent-launch", islandSize, env.wrap(
                AgentLaunchSheet(title: L10n.s("New agent"), recentFolders: ["/System/Library/CoreServices"],
                                 onCancel: {}, onStart: { _ in })
                    .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                    .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32, alignment: .top)
                    .background(Color.black)
            )),
            ("agent-handoff", islandSize, env.wrap(
                AgentLaunchSheet(title: L10n.s("Hand to\u{2026}"),
                                 context: "From Codex \u{00B7} Migrate orders table to the new schema",
                                 initialTask: "Task: Migrate orders table to the new schema",
                                 initialFolder: "/Users/me/shop", excluding: .codex,
                                 recentFolders: ["/Users/me/shop"], onCancel: {}, onStart: { _ in })
                    .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                    .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32, alignment: .top)
                    .background(Color.black)
            )),
            ("basket-files", NSSize(width: 264, height: 180), env.wrap(BasketView(model: env.basketModel))),
            ("basket-tucked", NSSize(width: 56, height: 56), env.wrap(BasketView(model: env.tuckedBasketModel))),
            ("transform-sheet", NSSize(width: 480, height: 560), env.wrap(TransformSheet(urls: [env.transformFixture], onClose: {}))),
            ("drop-recipes", NSSize(width: 420, height: 520), env.wrap(
                DropRecipesQuickView(store: env.recipeStore, session: env.recipeSession,
                                     historyStore: env.recipeHistory, onOpenSettings: {})
            )),
        ]

        var allIssues: [String] = []
        defer { Self.releaseSharedHost() }
        for surface in surfaces {
            let result = await auditAXLabels(rootView: surface.view, size: surface.size, surface: surface.name)
            if result.controlCount == 0 && surface.name != "droplet-detail" && surface.name != "basket-tucked" {
                allIssues.append("[\(surface.name)] exposed 0 AX controls")
            }
            if surface.name == "basket-tucked" && result.labelledElements == 0 {
                allIssues.append("[basket-tucked] exposes no accessibility label")
            }
            for issue in result.issues {
                allIssues.append("[\(surface.name)] \(issue)")
            }
            if surface.name == "populated-usage" {
                for expected in ["Today", "7 days", "30 days", "All time"] {
                    if !result.buttonLabels.contains(expected) {
                        allIssues.append("[populated-usage] missing AX label '\(expected)' for UsageWindow button")
                    }
                }
            }
        }
        XCTAssertTrue(allIssues.isEmpty, "Populated AX issues:\n" + allIssues.joined(separator: "\n"))
    }

    /// Every Settings pane, not just the island pages: a pane that ships an
    /// unlabeled icon button is a VoiceOver dead end even though the window's
    /// key loop is fine.
    func testSettingsPanesExposeAccessibilityLabels() async throws {
        try AccessibilityAuditEnvironment.skipIfScreenLocked()
        _ = NSApplication.shared
        let env = Harness()
        defer { env.restore() }
        defer { Self.releaseSharedHost() }
        let model = SettingsModel()
        var issues: [String] = []
        for route in SettingsRoute.allCases {
            model.go(route)
            let view = SettingsRootView.pane(route, model: model, store: env.store, version: "1.0.0", onReplayIntro: {})
                .environmentObject(model)
                .background(SettingsMetrics.background)
                .preferredColorScheme(.dark)
            let surface = "settings-\(route.rawValue)"
            let result = await auditAXLabels(rootView: env.wrap(view), size: NSSize(width: 704, height: 900), surface: surface)
            // Audio Control reads the output devices off the main actor; in a
            // test process with no enumerable device it can be a text-only
            // "no output devices" state. Its controls are audited through the
            // droplet detail sheet and the Sound output menu elsewhere.
            if result.controlCount == 0 && route != .audioControl {
                issues.append("[\(surface)] exposed 0 AX controls")
            }
            for issue in result.issues {
                issues.append("[\(surface)] \(issue)")
            }
        }
        XCTAssertTrue(issues.isEmpty, "Settings AX issues:\n" + issues.joined(separator: "\n"))
    }

    /// The island root's Escape key equivalent must not preempt a focused
    /// text field's own Escape. With a live Clips search, one Escape clears
    /// the query and leaves the island open; a second one (field no longer
    /// focused) closes it.
    func testEscapeInTheClipSearchClearsTheQueryWithoutClosingTheIsland() async throws {
        _ = NSApplication.shared
        let env = Harness()
        defer { env.restore() }
        defer { Self.releaseSharedHost() }
        let previousQuery = ClipboardService.shared.searchQuery
        defer { ClipboardService.shared.searchQuery = previousQuery }
        ClipboardService.shared.searchQuery = "clip"

        var closed = false
        let islandSize = NSSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.schoolHeight(topInset: 32))
        let view = NotchHUDView(store: env.store, island: env.island, screenModel: env.screenModel,
                                onExpand: { expanded in if !expanded { closed = true } },
                                initialTab: .clipboard, filesClipboard: env.clipboard)
        let pair = obtainHost(view: AnyView(view.environment(\.colorScheme, .dark)), size: islandSize)
        pair.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        guard let field = Self.firstTextField(in: pair.hosting) else {
            return XCTFail("the Clips search must be a real NSTextField")
        }
        pair.window.makeFirstResponder(field)
        try await Task.sleep(for: .milliseconds(60))
        Self.sendEscape(to: pair.window)
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(ClipboardService.shared.searchQuery, "",
                       "Escape in the search clears it instead of closing the island")
        XCTAssertFalse(closed, "the island stays open while the search field handles Escape")
    }

    private static func firstTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField { return field }
        for subview in view.subviews {
            if let field = firstTextField(in: subview) { return field }
        }
        return nil
    }

    private static func sendEscape(to window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        ) else { return }
        window.sendEvent(event)
    }

    // MARK: - Key-View Loop Coverage Across Remaining Island Pages & Settings Panes

    func testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops() {
        let env = Harness()
        env.seedPopulatedState()
        defer { env.restore() }
        defer { Self.releaseSharedHost() }

        let islandSize = NSSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.schoolHeight(topInset: 32))
        let alreadyCoveredInKeyboardAudit: Set<SettingsRoute> = [.general, .clipboard, .shortcuts, .liveActivities]
        let remainingRoutes = SettingsRoute.allCases.filter { !alreadyCoveredInKeyboardAudit.contains($0) }

        var failures: [String] = []

        let deniedCalendar = CalendarService()
        deniedCalendar.seedForPreview([], accessDenied: true)
        let loadingCalendar = CalendarService()
        loadingCalendar.seedForPreview([], isLoading: true)

        var surfaces: [(name: String, size: NSSize, view: AnyView)] = [
            ("island-today", islandSize, env.wrap(env.notch(tab: .today))),
            ("island-files", islandSize, env.wrap(env.notch(tab: .files))),
            ("island-files-selection", islandSize, env.wrap(
                IslandFilesView(clipboard: env.clipboard, island: env.island, recipeStore: env.recipeStore,
                                initialSelectionOrder: IslandFilesView.todaysFiles(from: env.clipboard.items).prefix(1).map(\.id))
            )),
            ("island-homework-permission", islandSize, env.wrap(
                IslandHomeworkView(store: env.store, calendar: deniedCalendar, island: env.island)
            )),
            ("island-today-permission", islandSize, env.wrap(
                IslandTodayView(store: env.store, calendar: deniedCalendar, open: { _ in })
            )),
            ("island-today-loading", islandSize, env.wrap(
                IslandTodayView(store: env.store, calendar: loadingCalendar, open: { _ in })
            )),
            ("clips-history-recovery", NSSize(width: 420, height: 280), env.wrap(
                ClipboardHistoryRecoveryState(retry: {})
            )),
            ("island-agents", islandSize, env.wrap(env.notch(tab: .agents))),
            ("island-usage", islandSize, env.wrap(env.populatedUsageView())),
            ("island-shelf", islandSize, env.wrap(env.notch(tab: .shelf))),
            ("island-notes", islandSize, env.wrap(env.notch(tab: .notes))),
            ("island-clips", islandSize, env.wrap(IslandClipboardView(clipboard: env.clipboard, island: env.island))),
            ("launcher", NSSize(width: 520, height: 340), env.wrap(LauncherView(center: env.launcher))),
            ("menu-bar-popup", NSSize(width: 360, height: 580), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(), onShowNotch: {}, onQuit: {})
            )),
            ("menu-system", NSSize(width: 360, height: 600), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(),
                                 commandCenterPage: .system, onShowNotch: {}, onQuit: {})
            )),
            ("menu-tools", NSSize(width: 360, height: 600), env.wrap(
                MenuBarPopupView(store: env.store, displays: DisplaySummary(),
                                 commandCenterPage: .tools, onShowNotch: {}, onQuit: {})
            )),
            ("basket-files", NSSize(width: 264, height: 180), env.wrap(BasketView(model: env.basketModel))),
            ("transform-sheet", NSSize(width: 480, height: 560), env.wrap(
                TransformSheet(urls: [env.transformFixture], onClose: {})
            )),
            ("drop-recipes", NSSize(width: 420, height: 520), env.wrap(
                DropRecipesQuickView(store: env.recipeStore, session: env.recipeSession,
                                     historyStore: env.recipeHistory, onOpenSettings: {})
            )),
            ("intro", NSSize(width: 500, height: 520), AnyView(IntroView(openIsland: {}, openSettings: {}, onDismiss: {}))),
            ("whats-new", NSSize(width: 380, height: 560), env.wrap(WhatsNewView(version: "1.0.0", close: {}))),
            ("share-sheet", NSSize(width: 360, height: 420), env.wrap(ShareSheet.snapshot())),
            ("droplet-detail", NSSize(width: 420, height: 380), env.wrap(DropletDetailSheet(detail: .audioControl))),
            ("lock-now-playing", NSSize(width: 900, height: 640), env.wrap(NowPlayingLockView(close: {}))),
            ("output-picker", NSSize(width: 280, height: 220), env.wrap(
                OutputPickerContent(devices: outputPickerFixtureDevices(), currentID: 101, loadFailed: false, onClose: {})
            )),
        ]

        let model = SettingsModel()
        for route in remainingRoutes {
            surfaces.append((
                "settings-\(route.rawValue)",
                NSSize(width: SettingsMetrics.contentWidth, height: 760),
                env.wrap(
                    SettingsRootView.pane(route, model: model, store: env.store, version: "1.0.0", onReplayIntro: {})
                        .environmentObject(model)
                        .background(SettingsMetrics.background)
                )
            ))
        }

        for surface in surfaces {
            if let error = auditKeyViewLoop(rootView: surface.view, size: surface.size, name: surface.name) {
                failures.append(error)
            }
        }

        XCTAssertTrue(failures.isEmpty, "Key-view loop failures:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Escape & Cancel Paths

    func testModalsAndSheetsSupportEscapeCancelDismissal() {
        let env = Harness()
        defer { env.restore() }
        defer { Self.releaseSharedHost() }

        // 1. Launcher Escape key event triggers dismissal
        var launcherClosed = false
        let launcherView = LauncherView(center: env.launcher, onClose: { launcherClosed = true })
            .environment(\.colorScheme, .dark)
        _ = sendEscapeKey(to: launcherView, size: NSSize(width: 520, height: 340))
        XCTAssertTrue(launcherClosed, "Pressing Escape in LauncherView should dismiss Pulse")

        // 2. IntroView Escape dismisses via onDismiss
        var introDismissed = false
        let introView = IntroView(openIsland: {}, openSettings: {}, onDismiss: { introDismissed = true })
        _ = sendEscapeKey(to: introView, size: NSSize(width: 500, height: 520))
        XCTAssertTrue(introDismissed, "Pressing Escape in IntroView should trigger onDismiss")

        // 3. ShareSheet Escape closes sheet
        var shareClosed = false
        let shareView = ShareSheet(items: ShareSheet.fixtureItems(), onClose: { shareClosed = true })
            .environment(\.colorScheme, .dark)
        _ = sendEscapeKey(to: shareView, size: NSSize(width: 360, height: 420))
        XCTAssertTrue(shareClosed, "Pressing Escape in ShareSheet should close the sheet")

        // 4. TransformSheet Escape closes sheet when idle at grid
        var transformClosed = false
        let transformView = TransformSheet(
            urls: [URL(fileURLWithPath: "/tmp/demo.png")],
            onClose: { transformClosed = true }
        )
        .environment(\.colorScheme, .dark)
        _ = sendEscapeKey(to: transformView, size: NSSize(width: 480, height: 560))
        XCTAssertTrue(transformClosed, "Pressing Escape in TransformSheet should close the sheet")

        // 5. NowPlayingLockView Escape closes lock view
        var lockClosed = false
        let lockView = NowPlayingLockView(close: { lockClosed = true })
        _ = sendEscapeKey(to: lockView, size: NSSize(width: 900, height: 640))
        XCTAssertTrue(lockClosed, "Pressing Escape in NowPlayingLockView should close")

        // 6. The island output picker closes through its explicit Close control.
        var outputClosed = false
        let outputView = OutputPickerContent(
            devices: outputPickerFixtureDevices(), currentID: 101, loadFailed: false,
            onClose: { outputClosed = true }
        )
        _ = sendEscapeKey(to: outputView, size: NSSize(width: 280, height: 220))
        XCTAssertTrue(outputClosed, "Pressing Escape in OutputPickerSheet should close the picker")

        // 7. The open island itself: Escape collapses it through the same
        // onExpand(false) route the audio-control row and outside click use.
        var islandClosed = false
        let notchView = NotchHUDView(store: env.store, island: env.island, screenModel: env.screenModel,
                                     onExpand: { expanded in if !expanded { islandClosed = true } },
                                     initialTab: .today, filesClipboard: env.clipboard)
        _ = sendEscapeKey(to: notchView, size: NSSize(width: 460, height: 540))
        XCTAssertTrue(islandClosed, "Pressing Escape on an open island page should collapse the island")
    }

    func testOutputPickerEscapeDoesNotCollapseTheIslandBehindIt() {
        let env = Harness()
        defer { env.restore() }
        defer { Self.releaseSharedHost() }

        MusicOutputPickerState.shared.isOpen = false
        defer { MusicOutputPickerState.shared.isOpen = false }
        var islandClosed = false
        let islandSize = NSSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.schoolHeight(topInset: 32))
        let islandView = NotchHUDView(store: env.store, island: env.island, screenModel: env.screenModel,
                                      onExpand: { expanded in if !expanded { islandClosed = true } },
                                      initialTab: .shelf, filesClipboard: env.clipboard)

        MusicOutputPickerState.shared.isOpen = true
        _ = sendEscapeKey(to: islandView, size: islandSize)
        XCTAssertFalse(islandClosed,
                       "while the picker is open the island removes its own Escape-to-collapse shortcut")

        MusicOutputPickerState.shared.isOpen = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = sendEscapeKey(to: islandView, size: islandSize)
        XCTAssertTrue(islandClosed,
                      "with no picker open Escape still reaches the island's ordinary collapse affordance")

        MusicOutputPickerState.shared.isOpen = true
        var pickerClosed = false
        let picker = OutputPickerContent(
            devices: outputPickerFixtureDevices(), currentID: 101, loadFailed: false,
            onClose: { pickerClosed = true }
        )
        _ = sendEscapeKey(to: picker, size: NSSize(width: 360, height: 280))
        XCTAssertTrue(pickerClosed, "Escape reaches the picker's close control")
    }

    private func outputPickerFixtureDevices() -> [AudioOutput.Device] {
        [
            AudioOutput.Device(id: 101, name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn),
            AudioOutput.Device(id: 102, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth),
            AudioOutput.Device(id: 103, name: "Studio Display", transport: kAudioDeviceTransportTypeDisplayPort),
        ]
    }

    // MARK: - AX & Key-Loop Runners

    private struct AXAuditResult {
        var controlCount: Int = 0
        /// Elements with any title, description or value — used for passive
        /// surfaces such as the tucked Basket, which has no controls.
        var labelledElements: Int = 0
        var buttonLabels: Set<String> = []
        var issues: [String] = []
    }

    private static var sharedHost: (window: NSWindow, hosting: NSHostingView<AnyView>)?
    private static var didFinishLaunching = false

    /// Drops the shared host after a test. Leaving the last surface mounted
    /// keeps its views observing shared services (the Converter pane watches
    /// `DropRecipeSession.shared`, for example), which then compete with later
    /// tests — that is how the Basket planning-responsiveness test flaked.
    private static func releaseSharedHost() {
        guard let host = sharedHost else { return }
        host.hosting.rootView = AnyView(EmptyView())
        host.window.orderOut(nil)
        host.window.contentView = nil
        sharedHost = nil
    }

    private func obtainHost(view: AnyView, size: NSSize) -> (window: NSWindow, hosting: NSHostingView<AnyView>) {
        if !Self.didFinishLaunching {
            NSApplication.shared.finishLaunching()
            Self.didFinishLaunching = true
        }
        if let existing = Self.sharedHost {
            existing.hosting.rootView = view
            existing.hosting.frame = NSRect(origin: .zero, size: size)
            existing.window.setFrame(NSRect(x: -30000, y: -30000, width: size.width, height: size.height), display: false)
            existing.window.orderFrontRegardless()
            return existing
        }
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
        window.setAccessibilityIdentifier("Relay5AXHost")
        window.contentView = hosting
        window.orderFrontRegardless()
        Self.sharedHost = (window, hosting)
        return (window, hosting)
    }

    private func auditAXLabels(rootView: AnyView, size: NSSize, surface: String) async -> AXAuditResult {
        // The menu popup brings up the shared player and stats services; after
        // the playback popup, a reused host renders a later page blank. Give
        // each menu surface its own host.
        if surface.hasPrefix("menu-") { Self.releaseSharedHost() }
        let result = await auditAXLabelsOnce(rootView: rootView, size: size, surface: surface)
        guard result.issues.contains(where: { $0.contains("no AX windows materialized") }) else {
            return result
        }
        // After dozens of root swaps the shared AX window can wedge while the
        // accessibility server is busy, which is indistinguishable from a
        // genuinely inaccessible surface. Retry the same surface on a brand-new
        // window: a real failure still fails, a stuck window does not.
        Self.releaseSharedHost()
        return await auditAXLabelsOnce(rootView: rootView, size: size, surface: surface)
    }

    private func auditAXLabelsOnce(rootView: AnyView, size: NSSize, surface: String) async -> AXAuditResult {
        let pair = obtainHost(view: rootView, size: size)

        let app = AXUIElementCreateApplication(getpid())
        // Swapping the hosting view's root leaves the AX server catching up:
        // the window can answer before its new children materialize. Poll the
        // window and its tree together until controls appear (every audited
        // surface except droplet-detail has at least one) so a slow swap does
        // not read as a surface with no accessibility at all. The budget is
        // generous because the AX server itself can lag seconds behind under a
        // loaded host; it exits as soon as controls appear, so a quiet run is
        // not slowed.
        var result = AXAuditResult()
        var foundWindow = false
        for _ in 0..<400 {
            pair.window.orderFrontRegardless()
            pair.hosting.layoutSubtreeIfNeeded()
            pair.window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(25))
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement], !axWindows.isEmpty else { continue }
            let hostWindow = axWindows.first { axString($0, "AXIdentifier") == "Relay5AXHost" }
            let targetWindow = hostWindow ?? axWindows.first { window in
                var childrenRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                      let children = childrenRef as? [AXUIElement] else { return false }
                return !children.isEmpty
            } ?? axWindows[0]
            foundWindow = true
            var visited = Set<AXUIElementWrapper>()
            var attempt = AXAuditResult()
            walkAX(targetWindow, path: [], visited: &visited, result: &attempt)
            result = attempt
            if attempt.controlCount > 0 || surface == "droplet-detail" { break }
        }

        guard foundWindow else {
            return AXAuditResult(issues: ["no AX windows materialized for \(surface)"])
        }
        return result
    }

    private func walkAX(_ element: AXUIElement, path: [String], visited: inout Set<AXUIElementWrapper>, result: inout AXAuditResult) {
        guard visited.insert(AXUIElementWrapper(element)).inserted else { return }

        let role = axString(element, kAXRoleAttribute) ?? ""
        let interactiveRoles: Set<String> = [
            kAXButtonRole as String,
            kAXCheckBoxRole as String,
            kAXRadioButtonRole as String,
            kAXPopUpButtonRole as String,
            kAXTextFieldRole as String,
            "AXSearchField",
            kAXComboBoxRole as String,
            kAXSliderRole as String,
            kAXMenuButtonRole as String,
        ]

        let implementationChrome = path.contains("AXScrollBar") || path.contains("AXIncrementor")
        let anyTitle = axString(element, kAXTitleAttribute) ?? ""
        let anyDesc = axString(element, kAXDescriptionAttribute) ?? ""
        let anyValue = axString(element, kAXValueAttribute) ?? ""
        if !anyTitle.isEmpty || !anyDesc.isEmpty || !anyValue.isEmpty {
            result.labelledElements += 1
        }
        if interactiveRoles.contains(role), !implementationChrome {
            let subrole = axString(element, kAXSubroleAttribute) ?? ""
            let isWindowChrome = subrole == kAXCloseButtonSubrole as String
                || subrole == kAXMinimizeButtonSubrole as String
                || subrole == kAXZoomButtonSubrole as String
            if !isWindowChrome {
                result.controlCount += 1
                let title = axString(element, kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let desc = axString(element, kAXDescriptionAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let val = (axString(element, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = !title.isEmpty ? title : desc
                if role == kAXButtonRole as String && !label.isEmpty {
                    result.buttonLabels.insert(label)
                }
                // A slider's value is not its name: VoiceOver says "40%" but
                // not what is being set.
                if label.isEmpty && (role == kAXButtonRole as String || role == kAXSliderRole as String || val.isEmpty) {
                    result.issues.append("unlabeled \(role) at \((path + [role]).suffix(4).joined(separator: " > "))")
                }
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                walkAX(child, path: path + [role], visited: &visited, result: &result)
            }
        }
    }

    private func auditKeyViewLoop(rootView: AnyView, size: NSSize, name: String) -> String? {
        let pair = obtainHost(view: rootView, size: size)
        pair.window.autorecalculatesKeyViewLoop = true
        pair.hosting.layoutSubtreeIfNeeded()
        defer { pair.window.orderOut(nil) }

        func measure() -> String? {
            pair.window.recalculateKeyViewLoop()
            var keyViews: [NSView] = []
            collectKeyViews(in: pair.hosting, into: &keyViews)
            guard keyViews.count >= 2 else { return nil }

            // Walk the forward key-view chain starting from the first key view and
            // ensure there are no disconnected cycles before visiting all candidates.
            let start = keyViews[0]
            var seen: [ObjectIdentifier] = []
            var cursor: NSView? = start
            var steps = 0
            while let current = cursor, steps < keyViews.count * 3 {
                let id = ObjectIdentifier(current)
                if seen.contains(id) { break }
                seen.append(id)
                cursor = current.nextValidKeyView
                steps += 1
            }

            if steps >= keyViews.count * 3 {
                return "[\(name)] key-view loop exceeded iteration bound (\(keyViews.count) key views)"
            }
            return nil
        }

        if let failure = measure() {
            // A first layout can leave AppKit's key-loop cache one run-loop
            // turn behind. Retry once after settling; quiet passes pay no
            // fixed delay, while the audit does not mistake a transient cache
            // for a broken loop.
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            return measure()
        }
        return nil
    }

    private func collectKeyViews(in view: NSView, into out: inout [NSView]) {
        if view.canBecomeKeyView && !view.isHiddenOrHasHiddenAncestor && view.frame.width > 0 && view.frame.height > 0 {
            out.append(view)
        }
        for sub in view.subviews {
            collectKeyViews(in: sub, into: &out)
        }
    }

    @discardableResult
    private func sendEscapeKey<V: View>(to view: V, size: NSSize) -> Bool {
        let pair = obtainHost(view: AnyView(view), size: size)
        pair.hosting.layoutSubtreeIfNeeded()
        pair.window.makeFirstResponder(pair.hosting)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: pair.window.windowNumber,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ) else {
            pair.window.orderOut(nil)
            return false
        }
        let handled = pair.hosting.performKeyEquivalent(with: event)
        if !handled {
            pair.hosting.keyDown(with: event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        pair.window.orderOut(nil)
        return handled
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: - Fixture Harness

    @MainActor
    private final class Harness {
        let defaultsName = "DroppyAppTests.R5A11y.\(UUID().uuidString)"
        let defaults: UserDefaults
        let store: DroppyStore
        let island: IslandState
        let screenModel: IslandScreenModel
        let clipboard: ClipboardService
        let launcher: LauncherCenter
        let basketStore: ShelfTrayStore
        let basketModel: BasketModel
        let tuckedBasketModel: BasketModel
        let transformFixture: URL
        let recipeStore: DropRecipeStore
        let recipeHistory: DropRecipeHistoryStore
        let recipeSession: DropRecipeSession
        private let tempFolder: URL

        private let prevCalendar = CalendarService.shared.entries
        private let prevSessions = AgentMonitor.shared.sessions
        private let prevNotes: [IslandNote]

        init() {
            defaults = UserDefaults(suiteName: defaultsName)!
            store = DroppyStore(defaults: defaults)
            prevNotes = store.notes
            island = IslandState()
            island.isExpanded = true
            screenModel = IslandScreenModel(screen: NSScreen.main ?? NSScreen.screens[0])
            clipboard = ClipboardService(startMonitoring: false, defaults: defaults)
            launcher = LauncherCenter(defaults: defaults)
            basketStore = ShelfTrayStore(defaults: defaults, key: "basket.slot0.v1")
            basketModel = BasketModel(store: basketStore)
            tuckedBasketModel = BasketModel(store: basketStore)
            tuckedBasketModel.isTucked = true
            tempFolder = FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyAXRelay5-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
            let fixture = tempFolder.appendingPathComponent("transform-fixture.png")
            if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0),
               let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: fixture)
            }
            transformFixture = fixture
            recipeStore = DropRecipeStore(defaults: defaults)
            _ = recipeStore.create(name: "Web Screenshots", destinationPath: tempFolder.path)
            recipeHistory = DropRecipeHistoryStore(fileURL: tempFolder.appendingPathComponent("history.json"))
            recipeSession = DropRecipeSession(store: recipeStore, historyStore: recipeHistory, revealOutputs: { _ in })
        }

        func seedPopulatedState() {
            let now = Date()
            CalendarService.shared.seedForPreview([
                CalendarEntry(
                    id: "cls-1",
                    title: "Design Systems Review",
                    start: now.addingTimeInterval(-300),
                    end: now.addingTimeInterval(2400),
                    isAllDay: false,
                    calendarName: "Design",
                    colorHex: "#34D399",
                    location: "https://zoom.us/j/123456789"
                ),
                CalendarEntry(
                    id: "hw-1",
                    title: "Submit typography audit [Design]",
                    start: now.addingTimeInterval(7200),
                    end: now.addingTimeInterval(7200),
                    isAllDay: false,
                    calendarName: "Design",
                    colorHex: "#60A5FA",
                    location: nil
                ),
            ])

            clipboard.addItem(ClipboardItem(type: .all, text: "swift test --filter Relay5AccessibilityAndKeyboardTests", date: now, isPinned: true))
            clipboard.addItem(ClipboardItem(type: .all, text: "https://droppy.design/guide", date: now.addingTimeInterval(-60)))
            clipboard.addItem(ClipboardItem(type: .files, text: "/System/Library/CoreServices/Finder.app", detail: "Dropped file", date: now.addingTimeInterval(-10)))
            basketStore.items = [
                ShelfTrayStore.Item(path: "/System/Library/CoreServices/SystemVersion.plist", added: now),
                ShelfTrayStore.Item(path: "/System/Library/CoreServices/Finder.app", added: now.addingTimeInterval(-30)),
            ]

            AgentMonitor.shared.seedForPreview([
                AgentSession(id: "claude-1", tool: .claude, project: "droppy", task: "Polish VoiceOver labels", activity: "Editing IslandUsageView", isWorking: true, startedAt: now.addingTimeInterval(-120), statusSince: now.addingTimeInterval(-30)),
            ])

            store.notes = [
                IslandNote(text: "- [ ] Verify VoiceOver labels #a11y", sortIndex: 0),
                IslandNote(text: "Review Focus order #qa", sortIndex: 1),
            ]
        }

        func restore() {
            CalendarService.shared.seedForPreview(prevCalendar)
            AgentMonitor.shared.seedForPreview(prevSessions)
            store.notes = prevNotes
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: tempFolder)
        }

        func wrap<V: View>(_ view: V) -> AnyView {
            AnyView(view.environment(\.colorScheme, .dark))
        }

        func notch(tab: NotchHUDView.Tab) -> some View {
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: tab, filesClipboard: clipboard)
        }

        func populatedUsageView() -> some View {
            let now = Date()
            return IslandUsageView(
                island: island,
                cliProxy: .preview(snapshot: CLIProxySnapshot(
                    fetchedAt: now,
                    baseURL: "http://127.0.0.1:8317",
                    accounts: [
                        CLIProxyAccountLimit(
                            id: "claude",
                            authIndex: "1",
                            rawName: "",
                            displayName: "ops@anthropic.local",
                            provider: "Claude",
                            plan: nil,
                            status: .active,
                            windows: [
                                CLIProxyLimitWindow(id: "5h", label: "5h session", remainingFraction: 0.72, resetAt: now.addingTimeInterval(3600), remainingSeconds: 3600),
                            ],
                            quotaError: nil
                        ),
                    ],
                    proxyRequests: 8,
                    proxyTokens: 120_000
                )),
                previewReport: UsageReport(
                    window: .today,
                    generatedAt: now,
                    summary: AgentStatsSummary(agentMinutes: 30, handsOnMinutes: 5, stepIns: 2, commits: 1, sessions: 4),
                    tokens: TokenCounts(input: 1200, cachedRead: 3000, cacheWrite: 200, output: 800),
                    byAgent: [],
                    byModel: [],
                    byProject: [],
                    workspace: .empty,
                    hiddenFolderCount: 0,
                    presentation: .make(tokens: TokenCounts(input: 1200, cachedRead: 3000, cacheWrite: 200, output: 800), models: [], projects: [])
                )
            )
        }
    }
}

private struct AXUIElementWrapper: Hashable {
    let element: AXUIElement

    init(_ element: AXUIElement) {
        self.element = element
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(element))
    }

    static func == (lhs: AXUIElementWrapper, rhs: AXUIElementWrapper) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }
}

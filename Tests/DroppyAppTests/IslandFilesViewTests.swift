import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class IslandFilesViewTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func makeService() -> (ClipboardService, UserDefaults, NSPasteboard) {
        let defaults = TestDefaults.make().defaults
        let pasteboard = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: pasteboard)
        return (service, defaults, pasteboard)
    }

    func testTodayScopeKeepsOnlyFileClipsFromTheSameCalendarDayInSourceOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 12))!
        let newest = ClipboardItem(type: .files, text: "/tmp/newest.pdf", date: calendar.date(byAdding: .hour, value: -1, to: now)!)
        let oldest = ClipboardItem(type: .files, text: "/tmp/oldest.pdf", date: calendar.startOfDay(for: now))
        let beforeToday = ClipboardItem(type: .files, text: "/tmp/yesterday.pdf", date: calendar.startOfDay(for: now).addingTimeInterval(-1))
        let afterToday = ClipboardItem(type: .files, text: "/tmp/tomorrow.pdf", date: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!)
        let text = ClipboardItem(type: .all, text: "not a file", date: now)

        XCTAssertEqual(
            IslandFilesView.todaysFiles(from: [newest, oldest, beforeToday, afterToday, text], now: now, calendar: calendar).map(\.id),
            [newest.id, oldest.id],
            "the page filters by calendar day only and must not re-sort the history order it is given"
        )
    }

    func testDisplayAndAccessibilityNamesUseFileNamesNeverDirectories() {
        let hiddenFolder = "/tmp/DroppyPrivateFixture"
        let item = ClipboardItem(type: .files, text: hiddenFolder + "/Relatório final de Geografia.pdf", date: Date(timeIntervalSince1970: 1_772_000_000))
        XCTAssertEqual(IslandFilesView.displayName(for: item), "Relatório final de Geografia.pdf")
        XCTAssertEqual(IslandFilesView.quickLookLabel(for: item), "Quick Look Relatório final de Geografia.pdf")
        XCTAssertTrue(IslandFilesView.rowAccessibilityLabel(for: item).contains("Relatório final de Geografia.pdf"))
        for value in [IslandFilesView.displayName(for: item), IslandFilesView.quickLookLabel(for: item), IslandFilesView.rowAccessibilityLabel(for: item)] {
            XCTAssertFalse(value.contains(hiddenFolder), "row copy must not expose the containing path")
        }

        let group = ClipboardItem(type: .files, text: hiddenFolder + "/one.pdf", filePaths: [hiddenFolder + "/one.pdf", hiddenFolder + "/two.pdf"])
        XCTAssertEqual(IslandFilesView.displayName(for: group), "2 files · one.pdf")
        XCTAssertEqual(IslandFilesView.quickLookLabel(for: group), "Quick Look one.pdf")
        XCTAssertFalse(IslandFilesView.displayName(for: group).contains(hiddenFolder))
    }

    func testHeaderAndScopeCopyIsCatalogedForPtPT() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let keys = [
            "%lld file · today only", "%lld files · today only", "Today only",
            "Drop here for Clips", "Tray is separate", "Tray", "Quick Look %@",
            "Opens the separate floating tray", "Opens Quick Look. Drag to copy this file.",
            "Drop files here or on the notch for Clips.\nThe floating tray is separate from this list.",
        ]
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "missing catalog key \(key)")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
            XCTAssertNotNil(localizations["pt-PT"], "missing pt-PT for \(key)")
        }
    }

    func testNarrowEmptyAndPopulatedRenderingHasNoClipboardPasteboardOrWindowSideEffects() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let (service, defaults, pasteboard) = makeService()
        service.addItem(ClipboardItem(type: .files, text: "/tmp/DroppyFilesRender/Relatório final de Geografia — erosão costeira.pdf"))
        service.addItem(ClipboardItem(type: .files, text: "/tmp/DroppyFilesRender/orçamento-dezembro.xlsx"))
        let empty = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let itemsBefore = service.items
        let dataBefore = defaults.data(forKey: "droppy.clipboard.v1")
        let pasteboardCountBefore = pasteboard.changeCount
        let windowCountBefore = NSApp.windows.count

        for width in [320.0, 388.0] {
            for clipboard in [service, empty] {
                let content = IslandFilesView(clipboard: clipboard, island: IslandState())
                    .frame(width: width, height: 328)
                    .environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: content)
                let image = try XCTUnwrap(renderer.nsImage)
                XCTAssertEqual(image.size.width, width, accuracy: 1)
            }
        }

        XCTAssertEqual(service.items, itemsBefore)
        XCTAssertEqual(defaults.data(forKey: "droppy.clipboard.v1"), dataBefore)
        XCTAssertEqual(pasteboard.changeCount, pasteboardCountBefore)
        XCTAssertEqual(NSApp.windows.count, windowCountBefore)
    }

    func testCompactActionTargetsAndUnchangedActionWiring() throws {
        XCTAssertEqual(IslandFilesView.actionTargetSize, 28)
        XCTAssertGreaterThanOrEqual(IslandFilesView.trayTargetWidth, 58)
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var source = ""
        for _ in 0..<6 {
            let viewDirectory = directory.appendingPathComponent("Sources/DroppyApp/Views")
            if FileManager.default.fileExists(atPath: viewDirectory.appendingPathComponent("IslandFilesView.swift").path) {
                let parts = try FileManager.default.contentsOfDirectory(atPath: viewDirectory.path)
                    .filter { $0 == "IslandFilesView.swift" || ($0.hasPrefix("IslandFilesView+") && $0.hasSuffix(".swift")) }
                    .sorted()
                source = try parts.map { try String(contentsOf: viewDirectory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(source.isEmpty, "missing IslandFilesView sources")
        for wiring in [
            "perform: clipboard.acceptDrop",
            "FilePreviewWindow.shared.show(url)",
            "NSItemProvider(object: url as NSURL)",
            "SharePanelController.shared.show(urls: [url])",
            "BasketController.active?.presentFromNotch()",
            ".onTapGesture",
        ] {
            XCTAssertTrue(source.contains(wiring), "missing unchanged wiring: \(wiring)")
        }
        XCTAssertTrue(source.contains(".frame(width: Self.actionTargetSize, height: Self.actionTargetSize)"))
        XCTAssertTrue(source.contains(".frame(minWidth: Self.trayTargetWidth, minHeight: Self.actionTargetSize)"))
        XCTAssertTrue(source.contains(".accessibilityAddTraits(selected ? .isSelected : [])"))
        XCTAssertFalse(source.contains("NSWorkspace.shared.icon(forFile:"), "rendering must not inspect the file at a user path for its icon")
        XCTAssertFalse(source.contains(".focusable"), "rows must not gain duplicated keyboard stops")
    }

    /// Batch review copy is derived in one pure seam used by both compact and
    /// context-menu entry points. It must report the honest preview counts and
    /// must not call a blocked empty preview "ready".
    func testReviewFeedbackTextDistinguishesReadyBlockedAndUnavailableHandoffs() {
        let recipe = DropRecipe(name: "Web", destinationPath: "/tmp/DroppyFilesReviewOut")
        let destination = URL(fileURLWithPath: "/tmp/DroppyFilesReviewOut")
        let readyInput = DropRecipeInput(url: URL(fileURLWithPath: "/tmp/ready.png"))
        let missingInput = DropRecipeInput(url: URL(fileURLWithPath: "/tmp/missing.png"))
        let ready = DropRecipePlanItem(
            id: readyInput.id,
            input: readyInput,
            sourceName: "ready.png",
            outcome: .ready(proposedFilename: "ready-web.jpg", destinationURL: destination, collisionRenamed: false)
        )
        let skipped = DropRecipePlanItem(
            id: missingInput.id,
            input: missingInput,
            sourceName: "missing.png",
            outcome: .unsupported(reason: .missing)
        )
        let runnable = DropRecipePlan(recipe: recipe, destinationIdentity: nil, validationIssues: [], items: [ready, skipped], part: nil)
        XCTAssertEqual(IslandFilesView.reviewFeedbackText(for: .staged(runnable)), "Preview ready: 1 ready · 1 skipped")

        let empty = DropRecipePlan(recipe: recipe, destinationIdentity: nil, validationIssues: [], items: [], part: nil)
        XCTAssertEqual(IslandFilesView.reviewFeedbackText(for: .staged(empty)), "Preview blocked: 0 ready · 0 skipped")
        XCTAssertEqual(IslandFilesView.reviewFeedbackText(for: .busy), "Drop Recipes already has unfinished work. Review or clear it there first.")
        XCTAssertEqual(IslandFilesView.reviewFeedbackText(for: .recipeChanged), "The chosen recipe changed. Choose it again.")
    }

    func testTodaysFilesFilteringAndHostedPagePerformanceAtFiveThousandClips() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let now = Date()
        let startOfToday = Calendar.current.startOfDay(for: now)
        service.items = (0..<5_000).map { index in
            if index < 200 {
                return ClipboardItem(
                    type: .files,
                    text: "/tmp/DroppyFilesBench/file-\(index).pdf",
                    detail: "Added file",
                    date: startOfToday.addingTimeInterval(Double(index * 60))
                )
            } else if index < 600 {
                return ClipboardItem(
                    type: .files,
                    text: "/tmp/DroppyFilesBench/old-\(index).pdf",
                    detail: "Added file",
                    date: startOfToday.addingTimeInterval(-Double((index - 199) * 60))
                )
            } else {
                return ClipboardItem(
                    type: .all,
                    text: "Clipboard text entry \(index)",
                    detail: "Copied text",
                    date: now.addingTimeInterval(-Double(index))
                )
            }
        }

        var count = 0
        let filterMs = HostScaleCalibration.measureMinMs {
            count = 0
            for _ in 0..<60 {
                count += IslandFilesView.todaysFiles(from: service.items, now: now).count
            }
        }
        var cachedCount = 0
        let cachedFilterMs = HostScaleCalibration.measureMinMs {
            cachedCount = 0
            for _ in 0..<60 {
                cachedCount += service.todaysFiles(now: now).count
            }
        }
        XCTAssertEqual(cachedCount, 200 * 60)

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday)!
        XCTAssertEqual(service.todaysFiles(now: tomorrow).count, 0, "day rollover invalidates today's-files cache")
        service.addItem(ClipboardItem(type: .files, text: "/tmp/DroppyFilesBench/tomorrow.pdf", detail: "Added file", date: tomorrow))
        XCTAssertEqual(service.todaysFiles(now: tomorrow).count, 1, "item insert invalidates today's-files cache")

        let island = IslandState()
        let view = IslandFilesView(clipboard: service, island: island, initialSelectionOrder: Array(service.items.prefix(10).map(\.id)))
            .frame(width: 424, height: IslandPageMetrics.totalHeight)
            .environment(\.colorScheme, .dark)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: CGSize(width: 424, height: IslandPageMetrics.totalHeight))
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 424, height: IslandPageMetrics.totalHeight),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let renderMs = HostScaleCalibration.measureMinMs {
            for idx in 0..<10 {
                island.lastInteraction = Date().addingTimeInterval(Double(idx))
                hosting.needsLayout = true
                hosting.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }
        print(String(format: "FILES_5000_BENCH sixty_filter_ms=%.2f sixty_cached_ms=%.2f ten_layouts_ms=%.2f count=%d", filterMs, cachedFilterMs, renderMs, count))
        XCTAssertEqual(count, 200 * 60)
    }

    @MainActor
    func testXLargeTypeLayoutsExpandFilesScopeSettingsRowsAndLiveMock() {
        defer { DroppyUI.updateTypeScale(.large) }

        DroppyUI.updateTypeScale(.large)
        let defaultMock = NSHostingView(rootView: LiveMock().environment(\.dynamicTypeSize, .large))
        defaultMock.layoutSubtreeIfNeeded()
        let defaultRow = NSHostingView(
            rootView: SRow(title: "Management key", subtitle: "Stored only in this Mac's Keychain (local.febose.droppy.cliproxy).") {
                Text("Connect")
            }
            .frame(width: 480)
            .environment(\.dynamicTypeSize, .large)
        )
        defaultRow.layoutSubtreeIfNeeded()

        DroppyUI.updateTypeScale(.accessibility3)
        let xlargeMock = NSHostingView(rootView: LiveMock().environment(\.dynamicTypeSize, .accessibility3))
        xlargeMock.layoutSubtreeIfNeeded()
        let xlargeRow = NSHostingView(
            rootView: SRow(title: "Management key", subtitle: "Stored only in this Mac's Keychain (local.febose.droppy.cliproxy).") {
                Text("Connect")
            }
            .frame(width: 480)
            .environment(\.dynamicTypeSize, .accessibility3)
        )
        xlargeRow.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(xlargeMock.fittingSize.width, defaultMock.fittingSize.width)
        XCTAssertGreaterThan(xlargeMock.fittingSize.height, defaultMock.fittingSize.height)
        XCTAssertGreaterThan(xlargeRow.fittingSize.height, defaultRow.fittingSize.height)

        let defaultsName = "DroppyAppTests.FilesXLarge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let service = ClipboardService(startMonitoring: false, defaults: defaults)
        let island = IslandState()
        let filesHost = NSHostingView(
            rootView: IslandFilesView(clipboard: service, island: island)
                .frame(width: 424, height: IslandPageMetrics.totalHeight)
                .environment(\.dynamicTypeSize, .accessibility3)
        )
        filesHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(filesHost.fittingSize.height, IslandPageMetrics.totalHeight - 1)
    }
}

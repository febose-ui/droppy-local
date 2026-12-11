import XCTest
@testable import DroppyApp

@MainActor
final class SettingsWiringTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DroppySync-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        TestDefaults.removeAll()
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testImportParsesJSONStringsObjectsAndPlainText() {
        XCTAssertEqual(ClipboardService.parseImport(Data(#"["a", " b ", ""]"#.utf8)), ["a", "b"])
        XCTAssertEqual(ClipboardService.parseImport(Data(#"[{"text":"one"},{"content":"two"},{"other":1}]"#.utf8)), ["one", "two"])
        XCTAssertEqual(ClipboardService.parseImport(Data(#"{"items":[{"string":"x"}]}"#.utf8)), ["x"])
        XCTAssertEqual(ClipboardService.parseImport(Data("first\nline\n\nsecond\r\n\r\n\n".utf8)), ["first\nline", "second"])
    }

    func testImportSkipsSavedClipsAndGoesBehindHistory() {
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addItem(ClipboardItem(type: .all, text: "kept"))
        XCTAssertEqual(clipboard.importTexts(["kept", "new", "new"]), 1)
        XCTAssertEqual(clipboard.items.map(\.text), ["kept", "new"])
        XCTAssertEqual(clipboard.importTexts(["new"]), 0)
    }

    func testSyncSharesOnlyTextAndMergesOtherMacsOnce() throws {
        let items = [
            ClipboardItem(type: .all, text: "hello"),
            ClipboardItem(type: .files, text: "/tmp/file.txt"),
            ClipboardItem(type: .code, text: "func x()"),
        ]
        XCTAssertEqual(ClipboardSync.shareable(items).map(\.text), ["hello", "func x()"])

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let other = [ClipboardSync.SharedClip(text: "from other", date: Date(timeIntervalSince1970: 100))]
        try JSONEncoder().encode(other).write(to: folder.appendingPathComponent("OTHER.json"))
        try JSONEncoder().encode([ClipboardSync.SharedClip(text: "mine", date: Date())]).write(to: folder.appendingPathComponent("ME.json"))

        let (first, merged, seen) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: [:], seenUpTo: [:])
        XCTAssertEqual(first.map(\.text), ["from other"])
        let (second, _, _) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: merged, seenUpTo: seen)
        XCTAssertTrue(second.isEmpty, "a clip merged once must not come back after it is deleted here")
    }

    func testSyncIsOffUnlessSwitchedOnUnderItsNewKey() {
        let sync = ClipboardSync(folder: folder, defaults: defaults)
        defaults.set(true, forKey: "settings.clipboard.sync")
        XCTAssertFalse(sync.isEnabled)
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        XCTAssertTrue(sync.isEnabled)
        XCTAssertEqual(sync.machineID, sync.machineID)
    }

    func testLRCParsingAndLineLookup() {
        let lines = LyricsService.parseLRC("""
        [ar:Someone]
        [00:01.50]First
        [00:05.00][00:20.00]Chorus
        [00:10.25]
        """)
        XCTAssertEqual(lines.map(\.time), [1.5, 5, 10.25, 20])
        XCTAssertNil(LyricsService.line(in: lines, at: 1))
        XCTAssertEqual(LyricsService.line(in: lines, at: 2), "First")
        XCTAssertEqual(LyricsService.line(in: lines, at: 7), "Chorus")
        XCTAssertNil(LyricsService.line(in: lines, at: 11), "an empty tag is an instrumental gap")
        XCTAssertEqual(LyricsService.line(in: lines, at: 25), "Chorus")
    }

    /// The sidebar is the whole inventory of pages. Adding or dropping a page
    /// has to change this list on purpose.
    func testSidebarInventoryIsTheWholeSettingsWindow() {
        let sidebar = SettingsRoute.sidebarGroups.flatMap { $0 } + SettingsRoute.dropletRows
        XCTAssertEqual(sidebar, [
            .general, .shelf, .basket, .clipboard, .lockScreen,
            .usage, .shortcuts, .liveActivities,
            .store,
            .about,
            .audioControl, .converter, .dropletsParity, .integrations,
        ])
        XCTAssertEqual(Set(sidebar).count, sidebar.count, "a page appears in the sidebar once")
        XCTAssertFalse(sidebar.contains(.account), "the identity header is the account row; a second row duplicates it")

        // Sub-pages have no sidebar row of their own; General stays lit for them.
        // Account is the large identity header above the list instead.
        let subpages: Set<SettingsRoute> = [.appearance, .permissions]
        XCTAssertEqual(Set(SettingsRoute.allCases), Set(sidebar).union(subpages).union([.account]))
        for page in subpages {
            XCTAssertFalse(sidebar.contains(page))
            XCTAssertEqual(page.sidebarRow, .general)
        }
        for page in sidebar {
            XCTAssertEqual(page.sidebarRow, page)
        }
    }

    @MainActor
    func testAccountSearchStillFindsTheIdentityHeaderDestination() {
        let model = SettingsModel()
        model.search = "account"
        XCTAssertTrue(model.matches(.account))
        model.search = "shelf"
        XCTAssertFalse(model.matches(.account))
    }

    func testEveryPageHasItsOwnNameIconAndSearchWords() {
        let titles = SettingsRoute.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count, "two pages share a name")
        for page in SettingsRoute.allCases {
            XCTAssertFalse(page.title.isEmpty)
            XCTAssertFalse(page.symbol.isEmpty)
            XCTAssertEqual(page.tint.count, 2, "\(page) needs a two-stop tint like its neighbours")
            XCTAssertFalse(page.keywords.isEmpty)
        }
    }

    /// Every row stores under `settings.*` once. A key that was already prefixed
    /// must not gain a second prefix, or the switch writes a key nothing reads.
    func testStorageKeysAreNeverPrefixedTwice() {
        XCTAssertEqual(SettingsKey.storageKey("converter.format"), "settings.converter.format")
        XCTAssertEqual(SettingsKey.storageKey("shelf.size"), "settings.shelf.size")
        XCTAssertEqual(SettingsKey.storageKey(SettingsKey.convertFormat), SettingsKey.convertFormat)
        XCTAssertEqual(SettingsKey.storageKey(SettingsKey.shelfAnimationSpeed), SettingsKey.shelfAnimationSpeed)
        XCTAssertFalse(SettingsKey.storageKey("converter.format").contains("settings.settings."))
    }

    func testStoreOnlyOffersWhatThisBuildHas() {
        func availability(_ name: String) -> DropletItem.Availability? {
            DropletCatalog.all.first { $0.name == name }?.availability
        }
        XCTAssertEqual(availability("Agents"), .page(.agents))
        XCTAssertEqual(availability("Converter"), .pane(.converter))
        XCTAssertEqual(availability("Weather"), .pane(.dropletsParity))
        if case .toggle(let key, _)? = availability("Lyrics") {
            XCTAssertEqual(key, LyricsService.enabledKey)
        } else {
            XCTFail("Lyrics should be a real install")
        }
    }

    /// The two features left open by the previous session have no reader in
    /// this build. They must be labelled "Coming later", never shown as working.
    /// Wi-Fi network names are implemented (WifiReader + LiveActivityCenter),
    /// so the feature left the Coming-later list.
    func testComingLaterCoversOnlyTheTwoUnbuiltFeatures() {
        XCTAssertEqual(ComingLater.routesWithInertControls, [.lockScreen, .audioControl])
        XCTAssertNotNil(ComingLater.notice(for: .lockScreen))
        XCTAssertNotNil(ComingLater.notice(for: .audioControl))
        // Every other page is still treated as a real, working feature.
        for page in SettingsRoute.allCases where !ComingLater.routesWithInertControls.contains(page) {
            XCTAssertNil(ComingLater.notice(for: page), "\(page) should not be marked Coming later")
        }
    }

    /// The note must explain what's missing and say it isn't in this build, so
    /// the owner is never left thinking a switch does something it doesn't.
    func testComingLaterCopyNamesTheMissingAPIAndSaysItIsNotInThisBuild() {
        let notices = [ComingLater.lockScreen, ComingLater.audioControl]
        for notice in notices {
            XCTAssertEqual(notice.title, "Coming later")
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("build"), "\(notice.title)")
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("yet"), "\(notice.title)")
        }
        XCTAssertTrue(ComingLater.lockScreen.detail.contains("SkyLight"))
        XCTAssertTrue(ComingLater.audioControl.detail.localizedCaseInsensitiveContains("process taps"))
    }

    /// The toolbar filter's All / Assigned / Unassigned choice reads a real
    /// shared key and actually filters the shortcuts list.
    func testShortcutListFilterDrivesTheSameKeyTheToolbarWrites() {
        XCTAssertEqual(ShortcutListFilter.key, "settings.shortcuts.filter")
        XCTAssertTrue(ShortcutListFilter.matches("All", assigned: true))
        XCTAssertTrue(ShortcutListFilter.matches("All", assigned: false))
        XCTAssertTrue(ShortcutListFilter.matches("Assigned", assigned: true))
        XCTAssertFalse(ShortcutListFilter.matches("Assigned", assigned: false))
        XCTAssertFalse(ShortcutListFilter.matches("Unassigned", assigned: true))
        XCTAssertTrue(ShortcutListFilter.matches("Unassigned", assigned: false))
        // Anything unknown fails open to the full list, never a blank pane.
        XCTAssertTrue(ShortcutListFilter.matches("garbage", assigned: false))
    }

    /// The Meetings switch in Live Activities is the exact key
    /// CallControlExecutor consults before sending a keystroke.
    func testMeetingsControlsToggleIsTheGateTheExecutorReads() {
        XCTAssertEqual(CallSettings.controlsEnabledKey, "settings.meetings.controls")
        XCTAssertEqual(SettingsKey.storageKey(CallSettings.controlsEnabledKey), CallSettings.controlsEnabledKey)
        XCTAssertFalse(CallSettings.controlsEnabled(defaults), "off by default")
        CallSettings.setControlsEnabled(true, defaults)
        XCTAssertTrue(CallSettings.controlsEnabled(defaults))
    }

    /// Every permission-free parity droplet is a store toggle that writes its
    /// own settings key; droplets that need consent keep the pane's
    /// explain-then-ask flow.
    func testStoreRowsToggleEveryPermissionFreeDroplet() {
        func availability(_ name: String) -> DropletItem.Availability? {
            DropletCatalog.all.first { $0.name == name }?.availability
        }
        for name in ["Timer", "Calculator", "Cleaner", "Batteries", "Teleprompter", "Obsidian", "Ring", "Emoji Picker", "Breather"] {
            guard case .toggle(let key, _)? = availability(name) else {
                XCTFail("\(name) should install by toggling its own settings key")
                continue
            }
            XCTAssertTrue(key.hasPrefix("settings.droplet.") || key == LyricsService.enabledKey,
                          "\(name) must write a real enable key, got \(key)")
        }
        // Translate toggles where the OS offers it, and is an honest
        // Coming-later row on macOS 14.
        switch availability("Translate") {
        case .toggle(let key, _): XCTAssertEqual(key, DropletKeys.translate)
        case .comingLater(let reason):
            XCTAssertTrue(reason.contains("macOS 15"), reason)
        default: XCTFail("Translate must be a toggle or a Coming-later row")
        }
        // Droplets that ask a permission keep the consent pane.
        for name in ["Weather", "Window Snap", "Voice Transcribe", "Camera", "Element Capture"] {
            XCTAssertEqual(availability(name), .pane(.dropletsParity), name)
        }
    }

    /// The Kaset YouTube Music row says why it cannot work instead of the bare
    /// "Not in this build".
    func testYouTubeMusicRowCarriesTheRealReason() {
        let item = DropletCatalog.all.first { $0.name == "Kaset YouTube Music" }
        guard case .comingLater(let reason)? = item?.availability else {
            XCTFail("Kaset YouTube Music should be a Coming-later row")
            return
        }
        XCTAssertEqual(reason, MediaSourceSupport.youTubeMusicNote)
        XCTAssertTrue(reason.hasPrefix("Coming later"))
    }

    /// A store toggle writes the key and notifies exactly that key — the same
    /// wiring the parity pane's consent path uses.
    func testStoreInstallWritesTheKeyAndNotifiesIt() {
        var notified: [String] = []
        DropletStoreInstall.set(true, for: DropletKeys.timer, in: defaults) { notified.append($0) }
        XCTAssertTrue(defaults.bool(forKey: DropletKeys.timer))
        XCTAssertEqual(notified, [DropletKeys.timer])
        DropletStoreInstall.set(false, for: DropletKeys.timer, in: defaults) { notified.append($0) }
        XCTAssertFalse(defaults.bool(forKey: DropletKeys.timer))
        XCTAssertEqual(notified, [DropletKeys.timer, DropletKeys.timer])
    }
    func testScreenshotWatchingStatesPermissionVisiblyInSettings() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var source = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsPanes.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                source = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        guard let row = source.split(separator: "\n").first(where: { $0.contains("Notice new screenshots") }) else {
            XCTFail("screenshot settings row not found")
            return
        }
        XCTAssertTrue(row.contains("subtitle:"), "the permission consequence must be visible before the owner opens help")
        XCTAssertTrue(row.contains("macOS may ask permission"))
    }

    func testViewsUseSettingsKeyRegistryInsteadOfRawAppStorageStrings() throws {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path), root.path != "/" {
            root.deleteLastPathComponent()
        }
        let viewsDir = root.appendingPathComponent("Sources/DroppyApp/Views")
        let enumerator = FileManager.default.enumerator(at: viewsDir, includingPropertiesForKeys: nil)
        var rawUsages: [String] = []
        while let file = enumerator?.nextObject() as? URL {
            guard file.pathExtension == "swift",
                  let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for (idx, line) in source.components(separatedBy: .newlines).enumerated()
            where line.contains("@AppStorage(\"settings.") {
                rawUsages.append("\(file.lastPathComponent):\(idx + 1)")
            }
        }
        XCTAssertTrue(rawUsages.isEmpty, "Use SettingsKey constants instead of raw @AppStorage literals: \(rawUsages)")

        let sourcesDir = root.appendingPathComponent("Sources/DroppyApp")
        let allSourcesEnum = FileManager.default.enumerator(at: sourcesDir, includingPropertiesForKeys: nil)
        let allowedFiles: Set<String> = ["SettingsModel.swift"]
        var rawRuntimeUsages: [String] = []
        while let file = allSourcesEnum?.nextObject() as? URL {
            guard file.pathExtension == "swift",
                  !allowedFiles.contains(file.lastPathComponent),
                  let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for (idx, line) in source.components(separatedBy: .newlines).enumerated()
            where line.contains("forKey: \"settings.")
                || line.contains("SettingsKey.bool(\"settings.")
                || line.contains("SettingsKey.string(\"settings.")
                || line.contains("SettingsKey.springResponse(forKey: \"settings.") {
                rawRuntimeUsages.append("\(file.lastPathComponent):\(idx + 1)")
            }
        }
        XCTAssertTrue(
            rawRuntimeUsages.isEmpty,
            "Use SettingsKey constants instead of raw settings.* defaults reads: \(rawRuntimeUsages)"
        )

        XCTAssertEqual(CLIProxyQuotaTier.forFraction(0.50), .healthy)
        XCTAssertEqual(CLIProxyQuotaTier.forFraction(0.49), .warning)
        XCTAssertEqual(CLIProxyQuotaTier.forFraction(0.20), .warning)
        XCTAssertEqual(CLIProxyQuotaTier.forFraction(0.19), .critical)
    }

    func testSnapshotColorSchemeDefaultsDarkAndHonoursLightOverride() {
        XCTAssertEqual(SnapshotRenderer.snapshotColorScheme(environment: [:]), .dark)
        XCTAssertEqual(SnapshotRenderer.snapshotColorScheme(environment: ["DROPPY_SNAPSHOT_COLOR_SCHEME": "light"]), .light)
        XCTAssertEqual(SnapshotRenderer.snapshotColorScheme(environment: ["DROPPY_SNAPSHOT_COLOR_SCHEME": "dark"]), .dark)
    }

    func testSnapshotMatrixCoversEverySettingsRouteExactlyOnce() {
        let routes = SnapshotRenderer.settingsMatrixScenes.map(\.route)
        let names = SnapshotRenderer.settingsMatrixScenes.map(\.name)
        XCTAssertEqual(Set(routes), Set(SettingsRoute.allCases))
        XCTAssertEqual(routes.count, Set(routes).count)
        XCTAssertEqual(names.count, Set(names).count)
    }

}

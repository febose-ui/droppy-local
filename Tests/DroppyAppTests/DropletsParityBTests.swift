import Foundation
import XCTest
@testable import DroppyApp

@MainActor
final class DropletsParityBTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Registry contribution

    func testPartBContributionHasFiveUniqueCapabilitiesAndHonestPermissions() {
        let capabilities = DropletsParityB.registryContribution
        XCTAssertEqual(capabilities.count, 5)
        XCTAssertEqual(Set(capabilities.map(\.id)).count, 5)
        XCTAssertEqual(Set(capabilities.map(\.storeName)).count, 5)
        XCTAssertEqual(Set(capabilities.map(\.view)).count, 5)
        for capability in capabilities {
            XCTAssertFalse(capability.summary.isEmpty)
            XCTAssertNotNil(capability.settingsKey)
            // Only the screen-capture droplet needs a permission, and it
            // explains what is asked and when.
            if capability.id == "textCapture" {
                XCTAssertNotNil(capability.permissionRequirement)
                XCTAssertTrue(capability.permissionRequirement!.contains("only when"))
            } else {
                XCTAssertNil(capability.permissionRequirement)
            }
        }
    }

    func testContributionSettingsKeysRoundTripInFreshDomain() {
        let defaults = TestDefaults.make().defaults
        for capability in DropletsParityB.registryContribution {
            guard let key = capability.settingsKey else { continue }
            defaults.set(true, forKey: key)
            XCTAssertTrue(defaults.bool(forKey: key))
        }
        XCTAssertEqual(defaults.bool(forKey: "settings.droplet.batteries"), true)
        XCTAssertEqual(defaults.bool(forKey: "settings.droplet.cleaner"), true)
    }

    // MARK: - Batteries

    func testBatteryParsingFromFixtureDictionary() {
        let device = BatteriesDroplet.parsePowerSource([
            BatteryKeys.current: 42,
            BatteryKeys.max: 100,
            BatteryKeys.charging: true,
            BatteryKeys.name: "InternalBattery-0",
        ])
        XCTAssertEqual(device?.level, 42)
        XCTAssertEqual(device?.isCharging, true)
        XCTAssertEqual(device?.name, "InternalBattery-0")
        XCTAssertEqual(device?.kind, .mac)
        XCTAssertTrue(device!.levelDescription.contains("Charging"))
    }

    func testBatteryParsingClampsAndRejectsIncompleteFixtures() {
        let over = BatteriesDroplet.parsePowerSource([BatteryKeys.current: 150, BatteryKeys.max: 100])
        XCTAssertEqual(over?.level, 100)
        let negative = BatteriesDroplet.parsePowerSource([BatteryKeys.current: -20, BatteryKeys.max: 100])
        XCTAssertEqual(negative?.level, 0)
        XCTAssertNil(BatteriesDroplet.parsePowerSource([BatteryKeys.current: 50]))
        XCTAssertNil(BatteriesDroplet.parsePowerSource([BatteryKeys.current: 50, BatteryKeys.max: 0]))
    }

    func testBluetoothRegistryParsingSortsDedupesAndSkipsUnknownLevels() {
        let devices = BatteriesDroplet.parseRegistryEntries([
            [BatteryKeys.percent: 80, BatteryKeys.deviceName: "Keyboard", BatteryKeys.address: "aa:bb"],
            [BatteryKeys.percent: 55, BatteryKeys.deviceName: "Mouse", BatteryKeys.address: "cc:dd"],
            [BatteryKeys.percent: 10, BatteryKeys.deviceName: "Keyboard", BatteryKeys.address: "aa:bb"],
            [BatteryKeys.deviceName: "No level device"],
            [BatteryKeys.percent: 130, BatteryKeys.deviceName: "Clamped", BatteryKeys.charging: true],
        ])
        XCTAssertEqual(devices.count, 3)
        XCTAssertEqual(devices.map(\.name), ["Clamped", "Keyboard", "Mouse"])
        XCTAssertEqual(devices.first?.level, 100)
        XCTAssertEqual(devices.first?.isCharging, true)
        XCTAssertEqual(devices[1].level, 80, "The first reading for an address wins")
        XCTAssertTrue(devices.allSatisfy { $0.kind == .bluetooth })
    }

    // MARK: - Teleprompter

    func testTeleprompterSpeedMath() {
        XCTAssertEqual(TeleprompterMath.clampedWPM(10), 30)
        XCTAssertEqual(TeleprompterMath.clampedWPM(5_000), 600)
        XCTAssertEqual(TeleprompterMath.clampedWPM(147.6), 148)
        XCTAssertEqual(TeleprompterMath.wordsPerSecond(180), 3.0, accuracy: 1e-9)
        let rate = TeleprompterMath.pointsPerSecond(
            wordsPerMinute: 180, wordsPerLine: 12, lineHeight: 30
        )
        XCTAssertEqual(rate, 7.5, accuracy: 1e-9)
        XCTAssertEqual(
            TeleprompterMath.offset(after: 10, wordsPerMinute: 180, wordsPerLine: 12, lineHeight: 30),
            75.0, accuracy: 1e-9
        )
        XCTAssertEqual(TeleprompterMath.offset(after: -4, wordsPerMinute: 180), 0)
        XCTAssertEqual(TeleprompterMath.pointsPerSecond(wordsPerMinute: 180, lineHeight: 0), 0)
    }

    func testTeleprompterRateIsMonotonicInWPM() {
        let slow = TeleprompterMath.pointsPerSecond(wordsPerMinute: 60)
        let fast = TeleprompterMath.pointsPerSecond(wordsPerMinute: 240)
        XCTAssertLessThan(slow, fast)
    }

    // MARK: - Text capture

    func testTextGroupingOrdersTopToBottomAndLeftToRight() {
        let lines = TextCaptureGrouping.group([
            RecognizedFragment(text: "world", x: 0.5, y: 0.80, confidence: 0.9),
            RecognizedFragment(text: "Second line", x: 0.1, y: 0.60, confidence: 0.9),
            RecognizedFragment(text: "Hello", x: 0.2, y: 0.801, confidence: 0.9),
        ])
        XCTAssertEqual(lines, ["Hello world", "Second line"])
    }

    func testTextGroupingRespectsToleranceAndConfidenceAndDropsBlanks() {
        let lines = TextCaptureGrouping.group([
            RecognizedFragment(text: "A", x: 0.1, y: 0.9, confidence: 0.9),
            RecognizedFragment(text: "B", x: 0.2, y: 0.5, confidence: 0.9),
            RecognizedFragment(text: "   ", x: 0.3, y: 0.5, confidence: 0.9),
            RecognizedFragment(text: "low", x: 0.4, y: 0.4, confidence: 0.2),
        ], minimumConfidence: 0.5)
        XCTAssertEqual(lines, ["A", "B"])
    }

    func testCleanedTextCollapsesSpacesAndDropsRepeatedLines() {
        let text = TextCaptureGrouping.cleanedText([
            "Hello   world", "Hello world", "Second  line",
        ])
        XCTAssertEqual(text, "Hello world\nSecond line")
    }

    // MARK: - Obsidian path containment

    func testVaultPathAcceptsNestedRelativePaths() throws {
        let vault = try makeTemporaryDirectory(named: "vault")
        let url = try VaultPaths.containedURL(for: "sub/note.md", in: vault)
        XCTAssertEqual(
            url.path,
            vault.resolvingSymlinksInPath().standardizedFileURL
                .appendingPathComponent("sub/note.md").path
        )
    }

    func testVaultPathRejectsTraversalAbsoluteAndEmpty() throws {
        let vault = try makeTemporaryDirectory(named: "vault")
        for bad in ["", "   ", "../secret.md", "notes/../../secret.md", "/etc/passwd", "~/secret.md"] {
            XCTAssertThrowsError(try VaultPaths.containedURL(for: bad, in: vault), "\(bad)") { error in
                let code = error as? VaultPathError
                XCTAssertTrue(code == .traversal || code == .absolutePath || code == .emptyPath)
            }
        }
    }

    func testVaultPathRejectsSymlinksThatLeaveTheVault() throws {
        let root = try makeTemporaryDirectory(named: "root")
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.md"))
        try FileManager.default.createSymbolicLink(
            at: vault.appendingPathComponent("escape"), withDestinationURL: outside
        )

        XCTAssertThrowsError(
            try VaultPaths.containedURL(for: "escape/secret.md", in: vault)
        ) { error in
            XCTAssertEqual(error as? VaultPathError, .outsideVault)
        }
        XCTAssertThrowsError(
            try VaultPaths.containedAbsoluteURL(outside.appendingPathComponent("secret.md"), in: vault)
        ) { error in
            XCTAssertEqual(error as? VaultPathError, .outsideVault)
        }
    }

    func testVaultPathDoesNotTreatSiblingPrefixAsInside() throws {
        let root = try makeTemporaryDirectory(named: "root")
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let sibling = root.appendingPathComponent("vault-other", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        XCTAssertFalse(VaultPaths.isDescendant(sibling, of: vault))
        XCTAssertTrue(VaultPaths.isDescendant(vault, of: vault))
        XCTAssertTrue(VaultPaths.isDescendant(vault.appendingPathComponent("a.md"), of: vault))
    }

    func testObsidianAppendStaysInsideVaultAndSavesBookmarkInInjectedDomain() throws {
        let folder = try makeTemporaryDirectory(named: "vault")
        let note = folder.appendingPathComponent("note.md")
        try Data("# Title\n".utf8).write(to: note)
        let outside = try makeTemporaryDirectory(named: "outside")
        let outsideNote = outside.appendingPathComponent("outside.md")
        try Data("keep".utf8).write(to: outsideNote)

        let defaults = TestDefaults.make().defaults
        let droplet = ObsidianDroplet()
        try droplet.connect(to: folder, defaults: defaults)
        XCTAssertNotNil(defaults.data(forKey: ObsidianDroplet.bookmarkKey))
        XCTAssertTrue(defaults.bool(forKey: ObsidianDroplet.enabledKey))
        XCTAssertEqual(droplet.notes.map(\.relativePath), ["note.md"])

        try droplet.append(to: "note.md", text: "a new line")
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("a new line"))

        XCTAssertThrowsError(try droplet.append(to: "../outside/outside.md", text: "bad"))
        XCTAssertEqual(try String(contentsOf: outsideNote, encoding: .utf8), "keep")

        droplet.disconnect(defaults: defaults)
        XCTAssertNil(defaults.data(forKey: ObsidianDroplet.bookmarkKey))
        XCTAssertFalse(defaults.bool(forKey: ObsidianDroplet.enabledKey))
    }

    func testObsidianAppendDoesNotOverwriteNonUTF8NoteOrDirectory() throws {
        let folder = try makeTemporaryDirectory(named: "vault-utf8")
        let sub = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let badNote = folder.appendingPathComponent("legacy.md")
        let rawBytes = Data([0x23, 0x20, 0xFF, 0xFE, 0x0A])
        try rawBytes.write(to: badNote)

        let defaults = TestDefaults.make().defaults
        let droplet = ObsidianDroplet()
        try droplet.connect(to: folder, defaults: defaults)

        XCTAssertThrowsError(try droplet.append(to: "legacy.md", text: "must not wipe"))
        XCTAssertEqual(try Data(contentsOf: badNote), rawBytes,
                       "Unreadable or non-UTF-8 note must remain byte-identical after failed append")

        XCTAssertThrowsError(try droplet.append(to: "sub", text: "not a file")) { error in
            XCTAssertEqual(error as? VaultPathError, .notAFile)
        }
        droplet.disconnect(defaults: defaults)
    }

    // MARK: - Cleaner

    func testCleanerAllowListIsStrict() {
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: "ClipImages", root: .applicationSupport))
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: "TrayCopies", root: .applicationSupport))
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: "DroppyCache", root: .caches))
        XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: "ClipImages", root: .caches))
        for bad in ["", ".", "..", "/etc", "~/Library", "ClipImages/sub", "ClipImages\\evil", "System"] {
            XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: bad, root: .applicationSupport), bad)
        }
    }

    func testCleanerResolvedURLRefusesSymlinkRedirect() throws {
        let root = try makeTemporaryDirectory(named: "support")
        let outside = try makeTemporaryDirectory(named: "outside")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("ClipImages"), withDestinationURL: outside
        )
        XCTAssertNil(CleanerAllowList.resolvedURL(
            relativePath: "ClipImages", root: .applicationSupport, base: root
        ))
    }

    func testCleanerSizeFormatting() {
        XCTAssertEqual(CleanerSize.format(0), "0 B")
        XCTAssertEqual(CleanerSize.format(512), "512 B")
        XCTAssertEqual(CleanerSize.format(1024), "1.0 KB")
        XCTAssertEqual(CleanerSize.format(1536 * 1024), "1.5 MB")
        XCTAssertEqual(CleanerSize.format(2 * 1024 * 1024 * 1024), "2 GB")
    }

    func testCleanerMeasurementAndValidationOnlyTouchAllowedTempPaths() throws {
        let support = try makeTemporaryDirectory(named: "support")
        let caches = try makeTemporaryDirectory(named: "caches")
        let images = support.appendingPathComponent("ClipImages", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: images.appendingPathComponent("a.txt"))
        try Data("12345".utf8).write(to: images.appendingPathComponent("b.txt"))

        XCTAssertEqual(CleanerDroplet.directorySize(images), 8)
        let collected = CleanerDroplet.collect(supportPath: support.path, cachePath: caches.path)
        XCTAssertEqual(collected.count, 3)
        let clip = collected.first { $0.relativePath == "ClipImages" }!
        XCTAssertEqual(clip.byteCount, 8)
        XCTAssertEqual(clip.formattedSize, "8 B")

        let valid = CleanerDroplet.validatedURL(
            for: clip, applicationSupport: support, caches: caches
        )
        XCTAssertEqual(valid?.path, images.resolvingSymlinksInPath().standardizedFileURL.path)

        var forged = clip
        forged.path = "/etc/passwd"
        XCTAssertNil(CleanerDroplet.validatedURL(for: forged, applicationSupport: support, caches: caches))
        forged = clip
        forged.relativePath = "System"
        XCTAssertNil(CleanerDroplet.validatedURL(for: forged, applicationSupport: support, caches: caches))

        let missing = support.appendingPathComponent("TrayCopies", isDirectory: true)
        XCTAssertFalse(CleanerDroplet.removeFolder(at: missing))
        XCTAssertTrue(CleanerDroplet.removeFolder(at: images))
        XCTAssertFalse(FileManager.default.fileExists(atPath: images.path))
    }

    func testBatteryParsingRejectsBooleansAndHandlesHugeCapacities() {
        XCTAssertNil(BatteriesDroplet.parsePowerSource([
            BatteryKeys.current: NSNumber(value: true),
            BatteryKeys.max: 100,
        ]))
        XCTAssertNil(BatteriesDroplet.parsePowerSource([
            BatteryKeys.current: 50,
            BatteryKeys.max: NSNumber(value: 1e30),
        ]))
        let huge = Int.max / 2
        let device = BatteriesDroplet.parsePowerSource([
            BatteryKeys.current: huge,
            BatteryKeys.max: huge,
        ])
        XCTAssertEqual(device?.level, 100)
    }

    func testTeleprompterReadScriptFileRejectsSymlinksAndOversizedFiles() throws {
        let dir = try makeTemporaryDirectory(named: "script")
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("script.txt")
        try Data("Hello teleprompter".utf8).write(to: script)
        XCTAssertEqual(TeleprompterDroplet.readScriptFile(at: script, limit: 64), "Hello teleprompter")
        XCTAssertNil(TeleprompterDroplet.readScriptFile(at: script, limit: 5))

        let link = dir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: script)
        XCTAssertNil(TeleprompterDroplet.readScriptFile(at: link, limit: 64))
    }

    // MARK: - Fixture helpers

    private func makeTemporaryDirectory(named: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyParityB-\(UUID().uuidString)-\(named)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

import Foundation
import os
import XCTest
@testable import DroppyApp

/// Pure checks for the local share-links half. No real archiving, clipboard
/// writes or network here — the lead does the live zip check.
final class ShareLinksTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Unique destination

    func testUniqueDestinationNeverOverwrites() {
        let folder = URL(fileURLWithPath: "/tmp/ShareExports", isDirectory: true)
        let taken: Set<String> = [
            folder.appendingPathComponent("Trip.zip").path,
            folder.appendingPathComponent("Trip 2.zip").path,
        ]
        let destination = ShareDestination.uniqueDestination(for: "Trip", extension: "zip", in: folder) {
            taken.contains($0.path)
        }
        XCTAssertEqual(destination.lastPathComponent, "Trip 3.zip")
        XCTAssertEqual(destination.deletingLastPathComponent().path, folder.path)
    }

    func testUniqueDestinationUsesAFallbackForAnEmptyName() {
        let folder = URL(fileURLWithPath: "/tmp/ShareExports", isDirectory: true)
        let destination = ShareDestination.uniqueDestination(for: "   ", extension: "zip", in: folder) { _ in false }
        XCTAssertEqual(destination.lastPathComponent, "Droppy Share.zip")
    }

    // MARK: - Size totals

    func testSizeTotalsSumKnownSizesAndFlagUnknownOnes() {
        let urls = [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b"), URL(fileURLWithPath: "/c")]
        let sizes: [String: Int64] = ["/a": 100, "/b": 250, "/c": -1]
        let result = ShareSize.totalBytes(for: urls) { sizes[$0.path] }
        XCTAssertEqual(result.bytes, 350)
        XCTAssertTrue(result.hasUnknown)
        XCTAssertTrue(ShareSize.formatted(result.bytes, hasUnknown: result.hasUnknown).hasSuffix("+"))
    }

    func testSizeTotalsAreExactWhenEverySizeIsKnown() {
        let urls = [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")]
        let result = ShareSize.totalBytes(for: urls) { $0.path == "/a" ? 512 : 488 }
        XCTAssertEqual(result.bytes, 1_000)
        XCTAssertFalse(result.hasUnknown)
    }

    // MARK: - Validation

    func testValidationRejectsMissingRemoteAndUnreadableItems() {
        let good = URL(fileURLWithPath: "/tmp/good.txt")
        let missing = URL(fileURLWithPath: "/tmp/missing.txt")
        let locked = URL(fileURLWithPath: "/tmp/locked.txt")
        let remote = URL(string: "https://example.com/file.txt")!
        let probe = ShareProbe(
            exists: { $0.path != missing.path },
            isReadable: { $0.path != locked.path },
            size: { _ in 1_000 }
        )
        let result = ShareValidation.validate([good, missing, locked, remote], probe: probe)
        XCTAssertEqual(result.accepted, [good])
        XCTAssertEqual(result.totalBytes, 1_000)
        XCTAssertTrue(result.rejections.contains(.missing("missing.txt")))
        XCTAssertTrue(result.rejections.contains(.unreadable("locked.txt")))
        XCTAssertTrue(result.rejections.contains(.remote("file.txt")))
        XCTAssertFalse(result.isValid)
    }

    func testValidationRejectsTooManyItems() {
        let urls = (0..<(ShareLimits.maximumItems + 1)).map { URL(fileURLWithPath: "/tmp/f\($0).txt") }
        let probe = ShareProbe(exists: { _ in true }, isReadable: { _ in true }, size: { _ in 1 })
        let result = ShareValidation.validate(urls, probe: probe)
        XCTAssertTrue(result.rejections.contains(.tooManyItems(ShareLimits.maximumItems + 1)))
        XCTAssertFalse(ShareLimits.withinItemCount(urls.count))
    }

    func testValidationRejectsTooLargeATotal() {
        let probe = ShareProbe(
            exists: { _ in true }, isReadable: { _ in true },
            size: { _ in ShareLimits.maximumTotalBytes + 1 }
        )
        let result = ShareValidation.validate([URL(fileURLWithPath: "/tmp/huge.bin")], probe: probe)
        XCTAssertTrue(result.rejections.contains(.tooLarge(ShareLimits.maximumTotalBytes + 1)))
        XCTAssertFalse(ShareLimits.withinTotalSize(result.totalBytes))
    }

    func testValidationRejectsAnEmptySelection() {
        let result = ShareValidation.validate([])
        XCTAssertEqual(result.rejections, [.emptySelection])
        XCTAssertFalse(result.isValid)
    }


    @MainActor
    func testZipValidationMeasuresTheFilesystemOffTheMainThread() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("share-main-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        try Data("share me".utf8).write(to: source)
        let usedMain = OSAllocatedUnfairLock(initialState: false)
        let probe = ShareProbe(
            exists: { _ in true },
            isReadable: { _ in true },
            size: { _ in
                if Thread.isMainThread { usedMain.withLock { $0 = true } }
                return 8
            }
        )

        let result = await ShareLinks.zipAndCopy(
            urls: [source], settings: ShareSettings(outputFolder: root), copyArchive: false, probe: probe
        )
        XCTAssertNotNil(result.archive)
        XCTAssertFalse(usedMain.withLock { $0 }, "recursive validation and size measurement must not run on the main thread")
    }

    // MARK: - Hosted label and uploader

    func testHostedLabelIsHonestAndShowsNoFakeLink() {
        XCTAssertEqual(HostedShare.label, "Hosted link — Coming later")
        XCTAssertTrue(HostedShare.reason.hasPrefix("Coming later"))
        XCTAssertTrue(HostedShare.reason.contains("account"))
        XCTAssertTrue(HostedShare.reason.contains("server"))
        XCTAssertFalse(HostedShare.reason.contains("http"))
        XCTAssertNil(ShareUploadResult.unavailable().link)
    }

    @MainActor
    func testDefaultUploaderNeverProducesALink() {
        let uploader = UnconfiguredShareUploader()
        var captured: ShareUploadResult?
        uploader.upload(archive: URL(fileURLWithPath: "/tmp/fake.zip")) { captured = $0 }
        guard let captured else {
            XCTFail("The default uploader must always complete.")
            return
        }
        XCTAssertNil(captured.link)
        XCTAssertFalse(captured.hasLink)
        XCTAssertEqual(captured.message, HostedShare.reason)
        XCTAssertEqual(captured, .unavailable())
    }

    @MainActor
    func testRequestHostedLinkNeverReturnsALink() async {
        let result = await ShareLinks.requestHostedLink(archive: URL(fileURLWithPath: "/tmp/fake.zip"))
        XCTAssertNil(result.link)
        XCTAssertFalse(result.hasLink)
        XCTAssertEqual(result.message, HostedShare.reason)
    }

    func testFailedShareResultHasNoArchive() {
        let result = ShareResult.failure("bad input")
        XCTAssertNil(result.archive)
        let archive = URL(fileURLWithPath: "/tmp/ok.zip")
        XCTAssertEqual(ShareResult.success(archive).archive, archive)
    }

    // MARK: - Settings (throwaway domain only)

    @MainActor
    func testOutputFolderSettingRoundTripsThroughThrowawayDefaults() {
        let domain = TestDefaults.make()
        XCTAssertNil(ShareSettings.read(from: domain.defaults).outputFolder)
        domain.defaults.set("/tmp/ShareExports", forKey: ShareSettingsKey.outputFolder)
        XCTAssertEqual(ShareSettings.read(from: domain.defaults).outputFolder?.path, "/tmp/ShareExports")
        domain.defaults.set("", forKey: ShareSettingsKey.outputFolder)
        XCTAssertNil(ShareSettings.read(from: domain.defaults).outputFolder)
    }

    // MARK: - Presentation wiring

    /// The tray tile and Clips file-row "Share with Droppy…" actions hand their
    /// URLs to the panel; the panel records the exact selection it presented.
    @MainActor
    func testSharePanelPresentsWhatTheCallSitesHandIt() {
        let controller = SharePanelController()
        let urls = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")]
        controller.show(urls: urls)
        XCTAssertEqual(controller.lastPresented.map(\.url), urls)
        XCTAssertEqual(controller.lastPresented.map(\.name), ["a.txt", "b.txt"])
        controller.dismiss()
    }
}

final class LocalShareLinkTests: XCTestCase {
    func testLocalLinkIsAFileURLNeverAHostedURL() {
        let archive = URL(fileURLWithPath: "/tmp/Droppy Share.zip")
        let link = LocalShareLink.urlString(for: archive)
        XCTAssertTrue(link.hasPrefix("file://"))
        XCTAssertFalse(link.hasPrefix("http://"))
        XCTAssertFalse(link.hasPrefix("https://"))
    }

    @MainActor
    func testLocalLinkPasteboardCarriesArchiveFileAndTextFlavors() {
        let name = NSPasteboard.Name("DroppyShareLinkTests-\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        let archive = URL(fileURLWithPath: "/tmp/Droppy Share.zip")

        ShareLinks.putLocalLinkOnClipboard(archive, board: board)

        let objects = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        XCTAssertEqual(objects, [archive])
        XCTAssertEqual(board.string(forType: .string), archive.absoluteString)
        XCTAssertEqual(board.pasteboardItems?.count, 1)
        XCTAssertTrue(board.pasteboardItems?.first?.types.contains(.fileURL) == true)
        XCTAssertTrue(board.pasteboardItems?.first?.types.contains(.string) == true)
    }

    func testLocalLinkStatesLimitsAndNoExpiry() {
        XCTAssertTrue(LocalShareLink.limitsSummary.contains("20"))
        XCTAssertTrue(LocalShareLink.limitsSummary.contains("GB"))
        XCTAssertTrue(LocalShareLink.expirySummary.contains("Local only"))
        XCTAssertTrue(LocalShareLink.expirySummary.contains("no expiry"))
    }

    func testLocalZipArchiverHonorsPreCancelledTaskWithoutLeavingPartialFile() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("droppy-zip-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("sample.txt")
        try Data("hello".utf8).write(to: input)
        let output = dir.appendingPathComponent("out.zip")

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await LocalZipArchiver.createArchive(for: [input], at: output)
        }
        do {
            try await task.value
            XCTFail("pre-cancelled zip must throw CancellationError")
        } catch is CancellationError {
            // Expected.
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}

final class ShareQuickActionTests: XCTestCase {
    func testShareTileIsADefaultAndSurvivesSerialization() {
        XCTAssertTrue(QuickAction.defaultTiles.contains(.shareLink))
        let parsed = QuickAction.parse(QuickAction.serialize(QuickAction.defaultTiles))
        XCTAssertEqual(parsed, QuickAction.defaultTiles)
        XCTAssertEqual(QuickAction.shareLink.title, "Copy local link")
        XCTAssertEqual(QuickAction.shareLink.symbol, "link")
    }
}

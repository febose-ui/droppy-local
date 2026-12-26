import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Pure checks for the file-transform program, plus a few real archive/image
/// runs that fit in a temp folder. The full per-op live run is in
/// TransformLiveRunTests. Every temporary path is cleaned up.
@MainActor
final class FileTransformTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = TestDefaults.make()
    }

    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func tempFolder(_ label: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(label, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Archive arguments and destinations

    func testZipArgumentsKeepDestinationFirstAndNamesInOrder() {
        let groups = ArchiveService.sourcesByParent(
            [URL(fileURLWithPath: "/in/a.png"), URL(fileURLWithPath: "/other/c.png"), URL(fileURLWithPath: "/in/b.png")]
        )
        XCTAssertEqual(groups.map(\.parent.path), ["/in", "/other"])
        XCTAssertEqual(groups.map(\.names), [["./a.png", "./b.png"], ["./c.png"]])
        let clash = ArchiveService.sourcesByParent(
            [URL(fileURLWithPath: "/in/one/a.png"), URL(fileURLWithPath: "/in/two/a.png")]
        )
        XCTAssertEqual(clash.map(\.parent.path), ["/in"])
        XCTAssertEqual(clash.map(\.names), [["./one/a.png", "./two/a.png"]], "same-named files must not overwrite each other")
        let args = ArchiveService.zipArguments(destination: URL(fileURLWithPath: "/out/Archive.zip"), names: groups[0].names)
        XCTAssertEqual(args, ["-r", "-q", "-y", "/out/Archive.zip", "./a.png", "./b.png"])
    }

    func testZipAndTarStoreBareNamesNotTheSourceFolderPath() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: source)

        for kind in [TransformKind.zip, .tarArchive] {
            let archive = try await TransformRunner.run(kind, on: [source]).outputs[0]
            let unpack: TransformKind = kind == .zip ? .unzip : .untar
            let unpacked = try await TransformRunner.run(unpack, on: [archive]).outputs[0]
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: unpacked.path), ["a.txt"])
        }
    }

    func testImageTransformsApplyTheOrientationTag() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let landscape = try XCTUnwrap(context.makeImage())
        let source = folder.appendingPathComponent("photo.jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            source as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        // Orientation 6: stored landscape, shown as portrait.
        CGImageDestinationAddImage(destination, landscape, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let output = try await TransformRunner.run(.compressImage, on: [source], options: .init(folder: folder)).outputs[0]
        let written = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(written, 0, nil))
        XCTAssertEqual([image.width, image.height], [20, 40])
    }

    func testHugePageRangeIsClampedToThePageCount() {
        XCTAssertEqual(Array(PdfTransform.parsePageRanges("2-999999999999", pageCount: 4)), [1, 2, 3])
        XCTAssertTrue(PdfTransform.parsePageRanges("900000000-999999999", pageCount: 4).isEmpty)
    }

    func testUnzipArgumentsNeverOverwriteAndTargetTheChosenFolder() {
        let args = ArchiveService.unzipArguments(
            archive: URL(fileURLWithPath: "/in/bundle.zip"),
            destination: URL(fileURLWithPath: "/out/bundle")
        )
        XCTAssertEqual(args, ["-n", "-q", "/in/bundle.zip", "-d", "/out/bundle"])
    }

    func testTarArgumentsForCreateAndExtract() {
        let create = ArchiveService.tarCreateArguments(
            destination: URL(fileURLWithPath: "/out/a.tar"),
            sources: [URL(fileURLWithPath: "/in/x"), URL(fileURLWithPath: "/in/y")]
        )
        XCTAssertEqual(create, ["-cf", "/out/a.tar", "-C", "/in", "./x", "./y"])
        let extract = ArchiveService.tarExtractArguments(
            archive: URL(fileURLWithPath: "/in/a.tar"),
            destination: URL(fileURLWithPath: "/out/a")
        )
        XCTAssertEqual(extract, ["-xf", "/in/a.tar", "-C", "/out/a"])
    }

    func testUnrarDestinationEndsInAPathSeparator() {
        let args = ArchiveService.unrarExtractArguments(
            archive: URL(fileURLWithPath: "/in/old.rar"),
            destination: URL(fileURLWithPath: "/out/old", isDirectory: true)
        )
        // unrar only recognises the trailing positional argument as a
        // destination directory when it ends in a path separator; without
        // one it is read as a file mask inside the archive and nothing is
        // extracted.
        XCTAssertEqual(args, ["x", "-y", "/in/old.rar", "/out/old/"])
        XCTAssertTrue(args.last?.hasSuffix("/") == true)
    }

    func testExtractDestinationIsFreshWhenFolderAlreadyExists() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("bundle"), withIntermediateDirectories: true)

        let first = ArchiveService.extractDestination(for: URL(fileURLWithPath: "/in/bundle.zip"), in: folder)
        XCTAssertEqual(first.lastPathComponent, "bundle 2")

        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        let second = ArchiveService.extractDestination(for: URL(fileURLWithPath: "/in/bundle.zip"), in: folder)
        XCTAssertEqual(second.lastPathComponent, "bundle 3")
    }

    // MARK: Tool labels

    func testArchiveToolLabelAppearsOnlyWhenNoExtractorIsInstalled() {
        XCTAssertEqual(
            ArchiveService.toolReason(hasSevenZip: false, hasRAR: false),
            "Coming later — install a 7z/RAR tool"
        )
        XCTAssertNil(ArchiveService.toolReason(hasSevenZip: true, hasRAR: false))
        XCTAssertNil(ArchiveService.toolReason(hasSevenZip: false, hasRAR: true))
        XCTAssertNil(ArchiveService.toolReason(hasSevenZip: true, hasRAR: true))

        XCTAssertNotNil(ArchiveService.findExecutable(anyOf: ["sh"]))
        XCTAssertNil(ArchiveService.findExecutable(anyOf: ["droppy-no-such-tool-xyz"]))
    }

    func testBackgroundRemoverAvailabilityLabel() {
        XCTAssertEqual(BackgroundRemover.availabilityLabel(supported: false), BackgroundRemover.unsupportedLabel)
        XCTAssertNil(BackgroundRemover.availabilityLabel(supported: true))
    }

    // MARK: Media compression maths

    func testQualitySearchPicksHighestQualityThatFits() {
        // Bigger quality → bigger file, a monotone fake size function.
        let qualities = [0.9, 0.7, 0.5, 0.3, 0.1]
        let best = MediaCompress.bestQuality(targetBytes: 600, qualities: qualities) { Int($0 * 1000) }
        XCTAssertEqual(best, 0.5)
    }

    func testQualitySearchFallsBackToLowestWhenNothingFits() {
        let qualities = [0.9, 0.7, 0.5]
        let best = MediaCompress.bestQuality(targetBytes: 1, qualities: qualities) { _ in 9999 }
        XCTAssertEqual(best, 0.5)
    }

    func testTargetBitrateIsClampedAndHandlesUnknownDuration() {
        XCTAssertEqual(MediaCompress.targetBitrate(targetBytes: 1_000_000, durationSeconds: 10), 800_000)
        XCTAssertEqual(MediaCompress.targetBitrate(targetBytes: 1_000_000, durationSeconds: 0), 100_000)
        XCTAssertEqual(MediaCompress.targetBitrate(targetBytes: 1, durationSeconds: 0.001), 100_000)
        XCTAssertEqual(MediaCompress.targetBitrate(targetBytes: 100_000_000, durationSeconds: 1), 20_000_000)
    }

    func testBitrateMapsToExportPresets() {
        XCTAssertEqual(MediaCompress.preset(forBitrate: 400_000), AVAssetExportPresetLowQuality)
        XCTAssertEqual(MediaCompress.preset(forBitrate: 1_500_000), AVAssetExportPresetMediumQuality)
        XCTAssertEqual(MediaCompress.preset(forBitrate: 6_000_000), AVAssetExportPresetHighestQuality)
    }

    // MARK: Time clamping

    func testTimeClampingKeepsPositiveOrderAndRespectsDuration() {
        let a = VideoTransform.clampedRange(start: 5, end: 12, duration: 20)
        XCTAssertEqual(a.start, 5)
        XCTAssertEqual(a.end, 12)

        let pastEnd = VideoTransform.clampedRange(start: 3, end: 999, duration: 10)
        XCTAssertEqual(pastEnd.end, 10)

        let negative = VideoTransform.clampedRange(start: -4, end: 2, duration: nil)
        XCTAssertEqual(negative.start, 0)
        XCTAssertEqual(negative.end, 2)
    }

    func testTimeClampingForcesAMinimumLength() {
        let short = VideoTransform.clampedRange(start: 4, end: 4, duration: 30)
        XCTAssertEqual(short.start, 4)
        XCTAssertEqual(short.end, 4 + VideoTransform.minimumLength)

        let atEnd = VideoTransform.clampedRange(start: 9.9, end: 10, duration: 10)
        XCTAssertEqual(atEnd.start, 10 - VideoTransform.minimumLength)
        XCTAssertEqual(atEnd.end, 10)

        let tinyVideo = VideoTransform.clampedRange(start: 0, end: 0, duration: 0.1)
        XCTAssertEqual(tinyVideo.start, 0)
        XCTAssertEqual(tinyVideo.end, 0.1)
    }

    // MARK: Page ranges

    func testPageRangeParsingHandlesRangesSinglesAndOpenEnds() {
        let ranges = PdfTransform.parsePageRanges("1-3, 5, 8-", pageCount: 10)
        XCTAssertEqual(Array(ranges), [0, 1, 2, 4, 7, 8, 9])
    }

    func testPageRangeParsingIgnoresInvalidAndOutOfBoundsParts() {
        let ranges = PdfTransform.parsePageRanges("0, 3-2, abc, 99, 2", pageCount: 4)
        XCTAssertFalse(ranges.contains(0))   // page 0 does not exist
        XCTAssertEqual(Array(ranges), [1, 2]) // 3-2 yields 2, and page 2
        XCTAssertTrue(PdfTransform.parsePageRanges("1", pageCount: 0).isEmpty)
    }

    // MARK: Metadata

    func testMetadataFieldListsAreStableAndLabelled() {
        XCTAssertTrue(MetadataStripper.imageMetadataKeys.contains(kCGImagePropertyExifDictionary as String))
        XCTAssertTrue(MetadataStripper.imageMetadataKeys.contains(kCGImagePropertyGPSDictionary as String))
        XCTAssertEqual(MetadataStripper.label(for: kCGImagePropertyExifDictionary as String), "EXIF")
        XCTAssertEqual(
            MetadataStripper.removedFields(
                present: Set([kCGImagePropertyExifDictionary as String, kCGImagePropertyGPSDictionary as String, "Other"]),
                target: .image
            ),
            ["EXIF", "GPS"]
        )
        XCTAssertEqual(
            MetadataStripper.removedFields(present: Set(["Author", "Creator", "Other"]), target: .pdf),
            ["Author", "Creator"]
        )
    }

    // MARK: Unique destinations never overwrite

    func testUniqueDestinationNeverOverwritesAnExistingFile() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = URL(fileURLWithPath: "/in/report.png")
        let first = FileConverter.uniqueDestination(for: source, extension: "jpg", in: folder)
        XCTAssertEqual(first.lastPathComponent, "report.jpg")
        try Data("taken".utf8).write(to: first)

        let second = FileConverter.uniqueDestination(for: source, extension: "jpg", in: folder)
        XCTAssertEqual(second.lastPathComponent, "report 2.jpg")
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(try Data(contentsOf: first), Data("taken".utf8))
    }

    // MARK: Image geometry

    func testFitFillAndRotationGeometry() {
        let source = CGSize(width: 400, height: 200)
        let fit = ImageTransform.fitSize(image: source, into: CGSize(width: 100, height: 100))
        XCTAssertEqual(fit.width, 100, accuracy: 0.001)
        XCTAssertEqual(fit.height, 50, accuracy: 0.001)

        let fill = ImageTransform.fillSize(image: source, into: CGSize(width: 100, height: 100))
        XCTAssertEqual(fill.width, 200, accuracy: 0.001)
        XCTAssertEqual(fill.height, 100, accuracy: 0.001)

        XCTAssertEqual(ImageTransform.exactSize(width: 64, height: 48), CGSize(width: 64, height: 48))
        XCTAssertEqual(ImageTransform.normalizedDegrees(-90), 270)
        XCTAssertEqual(ImageTransform.normalizedDegrees(450), 90)
        XCTAssertEqual(ImageTransform.rotatedSize(source, degrees: 90), CGSize(width: 200, height: 400))
        XCTAssertEqual(ImageTransform.rotatedSize(source, degrees: 180), source)
    }

    // MARK: GIF bounds

    func testGifFrameAndSizeBounds() {
        XCTAssertEqual(GifMaker.boundedFrameCount(200), GifMaker.maxFrames)
        XCTAssertEqual(GifMaker.boundedFrameCount(3), 3)
        XCTAssertEqual(GifMaker.boundedFrameCount(-2), 0)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: 0), 2)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: 0.1), 10)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: 999), 65_535)

        let scaled = GifMaker.scaledSize(for: CGSize(width: 1000, height: 500))
        XCTAssertEqual(scaled.width, GifMaker.maxDimension, accuracy: 0.001)
        XCTAssertEqual(scaled.height, GifMaker.maxDimension / 2, accuracy: 0.001)
        XCTAssertEqual(GifMaker.scaledSize(for: CGSize(width: 10, height: 10)), CGSize(width: 10, height: 10))
    }

    // MARK: Applicability and the new Quick Action

    func testFileCategoryAndApplicability() {
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/photo.jpg")), .image)
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/clip.mov")), .video)
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/doc.pdf")), .pdf)
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/bundle.zip")), .archiveZip)
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/files.tar")), .archiveTar)
        XCTAssertEqual(TransformRunner.category(for: URL(fileURLWithPath: "/p/old.rar")), .archiveOther)

        let photo = [URL(fileURLWithPath: "/p/photo.jpg")]
        XCTAssertTrue(TransformRunner.isApplicable(.resizeImage, to: photo))
        XCTAssertFalse(TransformRunner.isApplicable(.trimVideo, to: photo))
        XCTAssertFalse(TransformRunner.isApplicable(.makeGIF, to: photo))
        XCTAssertTrue(TransformRunner.isApplicable(
            .makeGIF, to: [URL(fileURLWithPath: "/p/a.png"), URL(fileURLWithPath: "/p/b.png")]
        ))
        XCTAssertTrue(TransformRunner.isApplicable(
            .combinePDF, to: [URL(fileURLWithPath: "/p/a.pdf"), URL(fileURLWithPath: "/p/b.pdf")]
        ))
        XCTAssertTrue(TransformRunner.isApplicable(.unzip, to: [URL(fileURLWithPath: "/p/bundle.zip")]))
        XCTAssertTrue(TransformRunner.isApplicable(.untar, to: [URL(fileURLWithPath: "/p/files.tar")]))
    }

    func testTransformQuickActionRoundTripsThroughSavedTiles() {
        XCTAssertEqual(QuickAction.transform.rawValue, "transform")
        XCTAssertEqual(QuickAction.transform.title, "Transform…")
        let saved = QuickAction.serialize([.clips, .transform])
        XCTAssertEqual(QuickAction.parse(saved), [.clips, .transform])
        // A duplicate from a hand-edited string is reduced to one tile.
        XCTAssertEqual(QuickAction.parse("transform,transform"), [.transform])
    }

    func testEmptyTransformInputsAndNonFiniteGifSizeAreGuarded() async {
        XCTAssertTrue(ArchiveService.sourcesByParent([]).isEmpty)
        do {
            _ = try await TransformRunner.run(.unzip, on: [])
            XCTFail("empty input list must throw instead of indexing urls[0]")
        } catch TransformError.unreadable {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        let nanSize = CGSize(width: CGFloat.nan, height: 100)
        XCTAssertTrue(GifMaker.scaledSize(for: nanSize).width.isNaN)
        let infSize = CGSize(width: CGFloat.infinity, height: 100)
        XCTAssertEqual(GifMaker.scaledSize(for: infSize), infSize)
        XCTAssertEqual(GifMaker.scaledSize(for: CGSize(width: 600, height: 300), maxDimension: .nan),
                       CGSize(width: 600, height: 300))
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: 1e20), 65_535)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: -1e20), 2)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: .nan), 10)
        XCTAssertEqual(GifMaker.frameDelay(secondsPerFrame: .infinity), 10)
        let partialNaN = CGSize(width: 600, height: CGFloat.nan)
        XCTAssertEqual(GifMaker.scaledSize(for: partialNaN).width, 600)
        XCTAssertTrue(GifMaker.scaledSize(for: partialNaN).height.isNaN)
        XCTAssertTrue(ImageTransform.fitSizeWithoutUpscaling(image: nanSize, maxEdge: 400).width.isNaN)
        XCTAssertEqual(ImageTransform.fitSize(image: infSize, into: CGSize(width: 200, height: 200)),
                       CGSize(width: 200, height: 200))
    }

    func testArchiveRunHonorsPreCancelledTask() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await ArchiveService.run(executable: "/bin/sleep", arguments: ["10"])
        }
        do {
            try await task.value
            XCTFail("pre-cancelled archive run must throw CancellationError")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

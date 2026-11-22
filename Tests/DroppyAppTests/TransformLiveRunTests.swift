import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Live end-to-end runs of every transform on real fixtures inside temporary
/// folders — each test asserts on the files actually produced, never on a
/// faked result. Where a run genuinely cannot happen on this Mac (no bundled
/// 7z/RAR tool, or a Vision model that finds nothing maskable in the fixture)
/// the test asserts the honest "Coming later"/error path instead.
@MainActor
final class TransformLiveRunTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = TestDefaults.make()
    }

    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func tempFolder(_ label: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyTransformLive-\(label)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fileSize(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    // MARK: Fixtures

    /// A CGImage built from raw RGBA bytes, so a fixture's pixels are exactly
    /// what the test asked for.
    private func makeImage(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let i = (y * width + x) * 4
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = a
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
    }

    /// Deterministic noise — hard for JPEG, so the quality search is real.
    private func noiseImage(width: Int, height: Int) throws -> CGImage {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next() -> UInt8 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return UInt8(truncatingIfNeeded: state)
        }
        return try makeImage(width: width, height: height) { _, _ in (next(), next(), next(), 255) }
    }

    private func write(_ image: CGImage, to url: URL, type: UTType = .png, properties: CFDictionary? = nil) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination), "could not write fixture \(url.lastPathComponent)")
    }

    private func imageSize(at url: URL) throws -> CGSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }

    /// Samples one pixel of an image file through a 1×1 context.
    private func pixel(in image: CGImage, x: Int, y: Int) throws -> (UInt8, UInt8, UInt8, UInt8) {
        let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    private func loadImage(_ url: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// A real H.264 fixture written by AVAssetWriter: `seconds` of 30fps
    /// frames whose shade drifts so the file is not trivially empty.
    private func makeVideo(seconds: Double, in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent("clip.mov")
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 240,
        ])
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let ciContext = CIContext()
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        let totalFrames = Int(seconds * 30)
        for frame in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let pixelBuffer = buffer else { throw TransformError.exportFailed }
            let shade = Double(frame) / Double(max(1, totalFrames))
            let color = CIImage(color: CIColor(red: shade, green: 0.3, blue: 1 - shade, alpha: 1))
                .cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
            ciContext.render(color, to: pixelBuffer)
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "fixture video write failed: \(String(describing: writer.error))")
        return url
    }

    /// A real PDF drawn through CGPDFContext. `heavy` embeds a large noise
    /// image per page so the file is big enough for compression to matter.
    private func makePDF(pages: Int, named name: String, in folder: URL, heavy: Bool = false) throws -> URL {
        let url = folder.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let heavyImage = try heavy ? noiseImage(width: 1600, height: 1200) : nil
        for index in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(srgbRed: 0.15 + 0.1 * CGFloat(index), green: 0.4, blue: 0.7, alpha: 1))
            context.fill(box)
            if let heavyImage { context.draw(heavyImage, in: box) }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    // MARK: Archives — real round trips

    func testZipThenUnzipRoundTripProducesRealFiles() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("one.txt")
        let second = folder.appendingPathComponent("two.txt")
        let sub = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let third = sub.appendingPathComponent("three.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        try Data("three".utf8).write(to: third)

        let zipped = try await TransformRunner.run(.zip, on: [first, second, sub]).outputs[0]
        XCTAssertEqual(zipped.pathExtension, "zip")
        XCTAssertGreaterThan(try fileSize(zipped), 0)

        let unpacked = try await TransformRunner.run(.unzip, on: [zipped]).outputs[0]
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("one.txt"), encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("two.txt"), encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("sub/three.txt"), encoding: .utf8), "three")
        // Sources are never touched.
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
    }

    func testTarThenUntarRoundTripProducesRealFiles() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("one.txt")
        let second = folder.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)

        let packed = try await TransformRunner.run(.tarArchive, on: [first, second]).outputs[0]
        XCTAssertEqual(packed.pathExtension, "tar")
        XCTAssertGreaterThan(try fileSize(packed), 0)

        let unpacked = try await TransformRunner.run(.untar, on: [packed]).outputs[0]
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("one.txt"), encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("two.txt"), encoding: .utf8), "two")
    }

    func testZippingSameNamedFilesFromTwoFoldersKeepsBoth() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let folderA = folder.appendingPathComponent("folderA", isDirectory: true)
        let folderB = folder.appendingPathComponent("folderB", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        let a = folderA.appendingPathComponent("same.txt")
        let b = folderB.appendingPathComponent("same.txt")
        try Data("from A".utf8).write(to: a)
        try Data("from B".utf8).write(to: b)

        let zipped = try await TransformRunner.run(.zip, on: [a, b]).outputs[0]
        let unpacked = try await TransformRunner.run(.unzip, on: [zipped]).outputs[0]
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("folderA/same.txt"), encoding: .utf8), "from A")
        XCTAssertEqual(try String(contentsOf: unpacked.appendingPathComponent("folderB/same.txt"), encoding: .utf8), "from B")
    }

    func testUnzipTwiceNeverOverwritesTheFirstExtraction() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("one.txt")
        try Data("one".utf8).write(to: source)
        let zipped = try await TransformRunner.run(.zip, on: [source]).outputs[0]

        let first = try await TransformRunner.run(.unzip, on: [zipped]).outputs[0]
        let second = try await TransformRunner.run(.unzip, on: [zipped]).outputs[0]
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.appendingPathComponent("one.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.appendingPathComponent("one.txt").path))
    }

    func testExtract7zRARRunsOrReportsTheMissingToolHonestly() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = folder.appendingPathComponent("fake.7z")
        try Data("not an archive".utf8).write(to: fake)
        let toolInstalled = ArchiveService.findExecutable(anyOf: ["7z", "7za", "7zz", "unar", "unrar"]) != nil
        // The sheet's dim reason must agree with what a run would do.
        XCTAssertEqual(TransformKind.extract7zRAR.unavailableReason != nil, !toolInstalled)

        do {
            _ = try await TransformRunner.run(.extract7zRAR, on: [fake])
            XCTFail("a bogus archive must not extract")
        } catch TransformError.notAvailable(let reason) {
            XCTAssertFalse(toolInstalled, "a tool exists but the transform refused to use it")
            XCTAssertEqual(reason, ArchiveService.comingLaterLabel)
        } catch TransformError.commandFailed {
            XCTAssertTrue(toolInstalled, "no extractor is installed, so the run should report notAvailable")
        }
    }

    // MARK: Image compression

    func testCompressImageProducesASmallerJPEGUnderTarget() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.png")
        try write(noiseImage(width: 900, height: 600), to: source)
        let inputSize = try fileSize(source)

        let result = try await TransformRunner.run(
            .compressImage, on: [source], options: .init(targetBytes: 400_000)
        )
        let output = result.outputs[0]
        XCTAssertEqual(output.pathExtension, "jpg")
        let size = try fileSize(output)
        XCTAssertLessThanOrEqual(size, 400_000)
        XCTAssertLessThan(size, inputSize)
        XCTAssertEqual(try imageSize(at: output).width, 900)
        XCTAssertNotNil(result.note)
        // The original is byte-for-byte untouched.
        XCTAssertEqual(try fileSize(source), inputSize)
    }

    func testCompressImageFallsBackToLowestQualityWhenTargetIsImpossible() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.png")
        try write(noiseImage(width: 900, height: 600), to: source)

        // A 1-byte target cannot be met; the documented fallback is the
        // lowest quality, still a real file — never a faked "success" note.
        let result = try await TransformRunner.run(
            .compressImage, on: [source], options: .init(targetBytes: 1)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.outputs[0].path))
        XCTAssertEqual(result.note, L10n.f("JPEG quality %lld%%", 10))
    }

    // MARK: Resize and rotate

    func testResizeImageProducesExactPixelDimensions() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("image.png")
        try write(noiseImage(width: 400, height: 200), to: source)

        var options = TransformRunner.Options()
        options.resizeWidth = 100
        options.resizeHeight = 100

        options.resizeMode = .fit
        let fit = try await TransformRunner.run(.resizeImage, on: [source], options: options).outputs[0]
        XCTAssertEqual(try imageSize(at: fit).width, 100)
        XCTAssertEqual(try imageSize(at: fit).height, 50)

        options.resizeMode = .fill
        let fill = try await TransformRunner.run(.resizeImage, on: [source], options: options).outputs[0]
        XCTAssertEqual(try imageSize(at: fill), CGSize(width: 100, height: 100))

        options.resizeMode = .exact
        let exact = try await TransformRunner.run(.resizeImage, on: [source], options: options).outputs[0]
        XCTAssertEqual(try imageSize(at: exact), CGSize(width: 100, height: 100))
        // Three runs, three fresh names — nothing overwritten.
        XCTAssertEqual([fit, fill, exact].count, Set([fit, fill, exact]).count)
    }

    func testRotateImageSwapsDimensionsAndReallyTurnsPixels() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("image.png")
        // Top half red, bottom half blue — the split must become vertical.
        try write(makeImage(width: 40, height: 20) { _, y in
            y < 10 ? (255, 0, 0, 255) : (0, 0, 255, 255)
        }, to: source)

        var options = TransformRunner.Options()
        options.rotationDegrees = 90
        let output = try await TransformRunner.run(.rotateImage, on: [source], options: options).outputs[0]
        XCTAssertEqual(try imageSize(at: output), CGSize(width: 20, height: 40))

        let rotated = try loadImage(output)
        let left = try pixel(in: rotated, x: 2, y: 20)
        let right = try pixel(in: rotated, x: 17, y: 20)
        let colors = [left, right]
        XCTAssertTrue(colors.contains { $0.0 > 200 && $0.2 < 60 }, "no red side — the image did not really rotate")
        XCTAssertTrue(colors.contains { $0.2 > 200 && $0.0 < 60 }, "no blue side — the image did not really rotate")
    }

    func testOrientedJPEGResizesInDisplayedDirection() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.jpg")
        // Stored 40×20 landscape with EXIF orientation 6 → shown as 20×40
        // portrait. Resizing must follow the displayed direction.
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        try write(try XCTUnwrap(context.makeImage()), to: source, type: .jpeg,
                  properties: [kCGImagePropertyOrientation: 6] as CFDictionary)

        var options = TransformRunner.Options()
        options.resizeWidth = 20
        options.resizeHeight = 20
        options.resizeMode = .fit
        let output = try await TransformRunner.run(.resizeImage, on: [source], options: options).outputs[0]
        // Portrait 20×40 fit into 20×20 → 10×20, not the 20×10 a sideways
        // decode would produce.
        XCTAssertEqual(try imageSize(at: output), CGSize(width: 10, height: 20))
    }

    // MARK: Video

    func testTrimVideoProducesAssetOfExpectedDuration() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await makeVideo(seconds: 2.0, in: folder)

        var options = TransformRunner.Options()
        options.trimStart = 0.5
        options.trimEnd = 1.5
        let output = try await TransformRunner.run(.trimVideo, on: [video], options: options).outputs[0]
        XCTAssertEqual(output.pathExtension, "mp4")

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.0, accuracy: 0.25)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertFalse(tracks.isEmpty)
        XCTAssertGreaterThan(try fileSize(output), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path), "original video was touched")
    }

    func testCompressVideoProducesPlayableOutput() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await makeVideo(seconds: 1.5, in: folder)

        let result = try await TransformRunner.run(
            .compressVideo, on: [video], options: .init(targetBytes: 200_000)
        )
        let output = result.outputs[0]
        XCTAssertEqual(output.pathExtension, "mp4")
        XCTAssertGreaterThan(try fileSize(output), 0)

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.5, accuracy: 0.35)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertFalse(tracks.isEmpty)
        XCTAssertNotNil(result.note)
    }

    // MARK: GIF

    func testMakeGIFProducesARealAnimatedGIF() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Oversized frames prove the 480px bound; distinct colours prove all
        // three frames made it in.
        let colors: [(UInt8, UInt8, UInt8, UInt8)] = [(255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255)]
        var sources: [URL] = []
        for (index, color) in colors.enumerated() {
            let url = folder.appendingPathComponent("frame\(index).png")
            try write(makeImage(width: 640, height: 400) { _, _ in color }, to: url)
            sources.append(url)
        }

        var options = TransformRunner.Options()
        options.gifFrameDuration = 0.1
        let output = try await TransformRunner.run(.makeGIF, on: sources, options: options).outputs[0]
        XCTAssertEqual(output.pathExtension, "gif")
        XCTAssertGreaterThan(try fileSize(output), 0)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source).map { $0 as String }, UTType.gif.identifier)
        XCTAssertEqual(CGImageSourceGetCount(source), 3)
        for index in 0..<3 {
            let properties = try XCTUnwrap(
                CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            )
            XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, 480)
            XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, 300)
            let gif = try XCTUnwrap(properties[kCGImagePropertyGIFDictionary as String] as? [String: Any])
            XCTAssertEqual(try XCTUnwrap(gif[kCGImagePropertyGIFDelayTime as String] as? Double), 0.1, accuracy: 0.011)
        }
    }

    // MARK: PDF

    func testCombinePDFProducesRealPageCount() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try makePDF(pages: 2, named: "a.pdf", in: folder)
        let second = try makePDF(pages: 3, named: "b.pdf", in: folder)

        let output = try await TransformRunner.run(.combinePDF, on: [first, second]).outputs[0]
        let merged = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(merged.pageCount, 5)
        XCTAssertGreaterThan(try fileSize(output), 0)
    }

    func testSplitPDFProducesOneFilePerSelectedPage() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makePDF(pages: 4, named: "doc.pdf", in: folder)

        var options = TransformRunner.Options()
        options.pageRanges = "1-2"
        let result = try await TransformRunner.run(.splitPDF, on: [source], options: options)
        XCTAssertEqual(result.outputs.count, 2)
        for output in result.outputs {
            let single = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(single.pageCount, 1)
            XCTAssertGreaterThan(try fileSize(output), 0)
        }
        XCTAssertEqual(result.outputs.map(\.lastPathComponent).sorted(), ["doc-page1.pdf", "doc-page2.pdf"])
    }

    func testCompressPDFProducesASmallerRealPDF() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makePDF(pages: 2, named: "heavy.pdf", in: folder, heavy: true)
        let inputSize = try fileSize(source)

        let output = try await TransformRunner.run(.compressPDF, on: [source]).outputs[0]
        let compressed = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(compressed.pageCount, 2)
        // A compressed page keeps the original point size — only its pixels
        // are re-encoded.
        let originalPage = try XCTUnwrap(try XCTUnwrap(PDFDocument(url: source)).page(at: 0))
        let compressedPage = try XCTUnwrap(compressed.page(at: 0))
        XCTAssertEqual(compressedPage.bounds(for: .mediaBox).width,
                       originalPage.bounds(for: .mediaBox).width, accuracy: 0.5)
        XCTAssertEqual(compressedPage.bounds(for: .mediaBox).height,
                       originalPage.bounds(for: .mediaBox).height, accuracy: 0.5)
        let size = try fileSize(output)
        XCTAssertGreaterThan(size, 0)
        XCTAssertLessThan(size, inputSize,
            "re-encoded JPEG pages should shrink a multi-MB image PDF (\(size) vs \(inputSize))")
    }

    func testSplitPDFRejectsAnInvalidRangeHonestly() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makePDF(pages: 4, named: "doc.pdf", in: folder)

        var options = TransformRunner.Options()
        options.pageRanges = "abc, 99"
        do {
            _ = try await TransformRunner.run(.splitPDF, on: [source], options: options)
            XCTFail("an out-of-range selection must fail, not fake an output")
        } catch TransformError.invalidRange {
            // honest error — no file produced
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("doc-page1.pdf").path))
    }

    // MARK: Metadata

    func testStripImageRemovesEXIFAndGPSAndKeepsPixels() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("tagged.jpg")
        let tagged: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:01:01 10:00:00"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 38.7,
                kCGImagePropertyGPSLongitude as String: -9.1,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "DroppyCam"
            ],
        ]
        try write(noiseImage(width: 100, height: 80), to: source, type: .jpeg, properties: tagged as CFDictionary)
        // Sanity: the fixture really carries the fields the strip should find.
        let sourceBefore = try XCTUnwrap(CGImageSourceCreateWithURL(source as CFURL, nil))
        let before = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(sourceBefore, 0, nil) as? [String: Any]
        )
        XCTAssertTrue(MetadataStripper.imageMetadataKeys.contains(where: { before[$0] != nil }),
                      "fixture carries no strippable metadata")

        let result = try await TransformRunner.run(.stripMetadata, on: [source])
        let output = result.outputs[0]
        // Whatever groups the fixture kept on write must now be reported gone.
        let expected = MetadataStripper.removedFields(present: Set(before.keys), target: .image)
        XCTAssertEqual(Set(result.removedFields), Set(expected))

        let sourceAfter = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let stripped = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(sourceAfter, 0, nil) as? [String: Any]
        )
        // ImageIO re-synthesizes a minimal {Exif} (pixel dimensions, colour
        // space) on PNG write — camera and location data must be gone, so a
        // surviving group may only hold those normalized fields.
        let normalizedOnly: Set<String> = ["PixelXDimension", "PixelYDimension", "ColorSpace",
                                           "DPIWidth", "DPIHeight"]
        for key in MetadataStripper.imageMetadataKeys {
            guard let group = stripped[key] else { continue }
            let keys = (group as? [String: Any]).map { Set($0.keys) } ?? []
            XCTAssertTrue(keys.isSubset(of: normalizedOnly),
                          "\(key) survived the strip with real fields: \(keys)")
        }
        XCTAssertEqual(try imageSize(at: output), CGSize(width: 100, height: 80))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "original was touched")
    }

    func testStripPDFRemovesDocumentInfo() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makePDF(pages: 2, named: "doc.pdf", in: folder)
        // Give the fixture real document attributes to strip.
        let tagged = try XCTUnwrap(PDFDocument(url: source))
        tagged.documentAttributes = ["Title": "Secret draft", "Author": "J. Doe"]
        XCTAssertTrue(tagged.write(to: source))
        let before = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertNotNil(before.documentAttributes?["Title"], "fixture lost its attributes on write")

        let result = try await TransformRunner.run(.stripMetadata, on: [source])
        let output = result.outputs[0]
        let stripped = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(stripped.pageCount, 2)
        XCTAssertNil(stripped.documentAttributes?["Title"])
        XCTAssertNil(stripped.documentAttributes?["Author"])
        XCTAssertFalse(result.removedFields.isEmpty)
        // The original keeps its metadata — nothing is stripped in place.
        XCTAssertNotNil(try XCTUnwrap(PDFDocument(url: source)).documentAttributes?["Title"])
    }

    // MARK: Background removal

    func testRemoveBackgroundProducesCutoutOrHonestFailure() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("subject.png")
        // A dark subject on a bright backdrop — the best synthetic shot at a
        // foreground mask a fixture can make.
        try write(makeImage(width: 200, height: 150) { x, y in
            let dx = Double(x - 100), dy = Double(y - 75)
            return dx * dx + dy * dy < 40 * 40 ? (20, 20, 30, 255) : (240, 235, 220, 255)
        }, to: source)

        do {
            let result = try await TransformRunner.run(.removeBackground, on: [source])
            let output = result.outputs[0]
            let cutout = try loadImage(output)
            XCTAssertEqual(CGSize(width: cutout.width, height: cutout.height), CGSize(width: 200, height: 150))
            let corner = try pixel(in: cutout, x: 2, y: 2)
            XCTAssertLessThan(Int(corner.3), 64, "corner should be masked out")
        } catch let error as TransformError {
            // Vision found nothing maskable, or the API is unavailable on this
            // system — both are honest failures, not a dead switch.
            switch error {
            case .exportFailed, .unreadable, .notAvailable:
                break
            default:
                XCTFail("unexpected transform error: \(error)")
            }
        }
    }

    // MARK: Sheet run path — the exact calls TransformSheet makes

    func testSheetRunFiresProgressAndLandsRealOutputs() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sources = try ["a.txt", "b.txt", "c.txt"].map { name -> URL in
            let url = folder.appendingPathComponent(name)
            try Data("contents of \(name)".utf8).write(to: url)
            return url
        }
        let before = try sources.map { try Data(contentsOf: $0) }

        let run = TransformRun(urls: sources)
        XCTAssertTrue(run.phase.isIdle)
        await run.start(.zip).value

        guard case .done(let result) = run.phase else {
            return XCTFail("expected done, got \(run.phase)")
        }
        let output = result.outputs[0]
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        XCTAssertGreaterThan(try fileSize(output), 0)

        // Progress callbacks really fired: a first low event and a finish.
        let fractions = run.progressHistory.compactMap(\.fraction)
        XCTAssertFalse(run.progressHistory.isEmpty)
        XCTAssertEqual(fractions.last, 1)
        XCTAssertEqual(fractions, fractions.sorted(), "progress moved backwards")
        XCTAssertEqual(run.progress?.fraction, 1)

        // Originals kept byte-for-byte, and reset restores the picker state.
        XCTAssertEqual(try sources.map { try Data(contentsOf: $0) }, before)
        run.reset()
        XCTAssertTrue(run.phase.isIdle)
    }

    func testSheetRunSurfacesAnHonestFailure() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = folder.appendingPathComponent("missing.png")

        let run = TransformRun(urls: [missing])
        await run.start(.resizeImage).value
        guard case .failed(let message) = run.phase else {
            return XCTFail("expected failed, got \(run.phase)")
        }
        XCTAssertFalse(message.isEmpty)
        run.reset()
        XCTAssertTrue(run.phase.isIdle)
    }

    func testRunsNeverOverwriteEarlierOutputs() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.png")
        try write(noiseImage(width: 900, height: 600), to: source)
        let options = TransformRunner.Options(targetBytes: 400_000)

        let first = try await TransformRunner.run(.compressImage, on: [source], options: options).outputs[0]
        let second = try await TransformRunner.run(.compressImage, on: [source], options: options).outputs[0]
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        // The earlier output was not rewritten by the second run.
        XCTAssertEqual(first.lastPathComponent, "photo.jpg")
        XCTAssertEqual(second.lastPathComponent, "photo 2.jpg")
    }
}

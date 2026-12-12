import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Hostile filesystem inputs for the Transform sheet and Drop Recipes. These
/// are live-file tests, not mocks: zero bytes, sparse multi-gigabyte input,
/// Unicode and maximum-length names, read-only originals, mid-run deletion,
/// cancellation and 500-file batches all land in per-test temporary folders.
@MainActor
final class TransformAwkwardInputTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders {
            restoreWritableBits(under: folder)
            try? FileManager.default.removeItem(at: folder)
        }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func makeFolder(_ label: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyTransformAwkward-\(label)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func restoreWritableBits(under root: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    private func writeImage(_ url: URL, width: Int = 48, height: Int = 32) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.45, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination), "could not write image fixture")
    }

    private func writePDF(_ url: URL, pages: Int = 2) throws {
        var box = CGRect(x: 0, y: 0, width: 240, height: 180)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1))
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
        XCTAssertNotNil(PDFDocument(url: url), "could not write PDF fixture")
    }

    private func recursiveFiles(under root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true { files.append(url) }
        }
        return files.sorted { $0.path < $1.path }
    }

    private func fileSize(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    /// 240 UTF-8 bytes before the extension: valid for the source, but too
    /// long once a transform adds its customary suffix unless naming is bounded.
    private func longBaseName() -> String {
        String(repeating: "a", count: 236) + "🧪"
    }

    // MARK: - Valid awkward inputs remain valid

    func testArchiveRoundTripAcceptsZeroByteUnicodeEmojiLongReadOnlyAnd500Files() async throws {
        for kind in [TransformKind.zip, .tarArchive] {
            let root = try makeFolder()
            let sourceRoot = root.appendingPathComponent("sources", isDirectory: true)
            let outputFolder = root.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

            var inputs: [URL] = []
            for index in 0..<497 {
                let url = sourceRoot.appendingPathComponent("file-\(index).txt")
                try Data().write(to: url)
                inputs.append(url)
            }
            let unicode = sourceRoot.appendingPathComponent("relatório café — çñ🧪.txt")
            let long = sourceRoot.appendingPathComponent(longBaseName() + ".txt")
            let readOnly = sourceRoot.appendingPathComponent("read only source.txt")
            for url in [unicode, long, readOnly] {
                try Data().write(to: url)
                inputs.append(url)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: readOnly.path)
            XCTAssertEqual(inputs.count, 500)

            var options = TransformRunner.Options()
            options.folder = outputFolder
            let archive = try await TransformRunner.run(kind, on: inputs, options: options).outputs[0]
            XCTAssertEqual(try fileSize(readOnly), 0, "read-only zero-byte source was modified")

            let unpackKind: TransformKind = kind == .zip ? .unzip : .untar
            var unpackOptions = TransformRunner.Options()
            unpackOptions.folder = root.appendingPathComponent("unpacked-root", isDirectory: true)
            try FileManager.default.createDirectory(at: unpackOptions.folder!, withIntermediateDirectories: true)
            let unpacked = try await TransformRunner.run(unpackKind, on: [archive], options: unpackOptions).outputs[0]
            let roundTripped = try recursiveFiles(under: unpacked)
            XCTAssertEqual(roundTripped.count, 500, "\(kind) lost files through a round trip")
            XCTAssertTrue(roundTripped.contains { $0.lastPathComponent == unicode.lastPathComponent })
            XCTAssertTrue(roundTripped.contains { $0.lastPathComponent == long.lastPathComponent })

            let second = try await TransformRunner.run(kind, on: inputs, options: options).outputs[0]
            XCTAssertNotEqual(archive, second, "a second archive must use collision numbering")
            XCTAssertGreaterThan(try fileSize(archive), 0)
        }
    }

    func testZipTwoGBSparseFileRoundTripsWithoutTouchingTheOriginal() async throws {
        let root = try makeFolder()
        let input = root.appendingPathComponent("sparse holey file.bin")
        FileManager.default.createFile(atPath: input.path, contents: nil)
        let handle = try FileHandle(forWritingTo: input)
        try handle.truncate(atOffset: 2_000_000_000)
        try handle.close()
        let before = try fileSize(input)
        XCTAssertEqual(before, 2_000_000_000)

        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = TransformRunner.Options()
        options.folder = out
        let archive = try await TransformRunner.run(.zip, on: [input], options: options).outputs[0]
        XCTAssertLessThan(try fileSize(archive), 100_000_000, "a sparse zero file should compress well")
        XCTAssertEqual(try fileSize(input), before, "archiving changed the sparse source")
    }

    // MARK: - Failure honesty: no silent omission, no partial artifacts

    func testArchiveCreationRefusesDeletedInputsAndRemovesPartialArchives() async throws {
        for kind in [TransformKind.zip, .tarArchive] {
            let root = try makeFolder()
            let present = root.appendingPathComponent("present.txt")
            let missing = root.appendingPathComponent("deleted mid-run.txt")
            try Data("present".utf8).write(to: present)
            try Data("missing".utf8).write(to: missing)
            try FileManager.default.removeItem(at: missing)
            let out = root.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var options = TransformRunner.Options()
            options.folder = out

            do {
                _ = try await TransformRunner.run(kind, on: [present, missing], options: options)
                XCTFail("\(kind) silently omitted a deleted input")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(missing.lastPathComponent),
                              "error should name the missing file, got: \(error.localizedDescription)")
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [],
                           "\(kind) left a partial archive behind")
        }
    }

    func testCorruptExtractionInputsFailAndLeaveNoEmptyOutputFolder() async throws {
        struct ExtractionCase {
            let kind: TransformKind
            let ext: String
        }
        for testCase in [
            ExtractionCase(kind: .unzip, ext: "zip"),
            ExtractionCase(kind: .untar, ext: "tar"),
            ExtractionCase(kind: .extract7zRAR, ext: "7z"),
        ] {
            let root = try makeFolder()
            let archive = root.appendingPathComponent("corrupt archive.\(testCase.ext)")
            if testCase.ext == "tar" {
                try Data("not a tar archive".utf8).write(to: archive)
            } else {
                try Data().write(to: archive)
            }
            let out = root.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var options = TransformRunner.Options()
            options.folder = out

            do {
                _ = try await TransformRunner.run(testCase.kind, on: [archive], options: options)
                if testCase.kind == .extract7zRAR,
                   ArchiveService.findExecutable(anyOf: ["7z", "7za", "7zz", "unar", "unrar"]) == nil {
                    // Without an optional extractor the honest notAvailable path is fine.
                } else {
                    XCTFail("a zero-byte \(testCase.ext) archive extracted successfully")
                }
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [],
                           "\(testCase.kind) left an empty extraction folder behind")
        }
    }

    func testZipCancellationAfterFirstPublishedGroupLeavesNoPartialArchive() async throws {
        let root = try makeFolder()
        var inputs: [URL] = []
        // One parent per input makes the implementation report progress between
        // process invocations, so cancellation is deterministic rather than a race.
        for index in 0..<40 {
            let parent = root.appendingPathComponent("in-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let file = parent.appendingPathComponent("payload-\(index).txt")
            try Data(String(repeating: "x", count: 4096).utf8).write(to: file)
            inputs.append(file)
        }
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = TransformRunner.Options()
        options.folder = out

        final class CancellationBox: @unchecked Sendable {
            private let lock = NSLock()
            private var task: Task<TransformResult, Error>?
            private var didCancel = false
            func set(_ task: Task<TransformResult, Error>) {
                lock.lock()
                self.task = task
                lock.unlock()
            }
            func cancelAfterProgress(_ event: TransformProgress) {
                guard event.fraction != nil else { return }
                lock.lock()
                let task = self.task
                let shouldCancel = task != nil && !didCancel
                if shouldCancel { didCancel = true }
                lock.unlock()
                if shouldCancel { task?.cancel() }
            }
        }

        let box = CancellationBox()
        let runningTask = Task {
            try await TransformRunner.run(.zip, on: inputs, options: options) { event in
                box.cancelAfterProgress(event)
            }
        }
        box.set(runningTask)
        do {
            _ = try await runningTask.value
            XCTFail("zip continued to completion after its task was cancelled")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("cancellation surfaced as the wrong error: \(error)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [],
                       "cancelled zip left a half-written archive")
    }

    func testMidRunInputDeletionFailsInsteadOfOmittingTheFileFromZip() async throws {
        let root = try makeFolder()
        var inputs: [URL] = []
        for index in 0..<12 {
            let parent = root.appendingPathComponent("in-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let file = parent.appendingPathComponent("payload-\(index).txt")
            try Data("payload \(index)".utf8).write(to: file)
            inputs.append(file)
        }
        let doomed = inputs[11]
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = TransformRunner.Options()
        options.folder = out

        final class DeleteBox: @unchecked Sendable {
            private let lock = NSLock()
            private var didDelete = false
            func deleteOnce(_ url: URL) {
                lock.lock()
                let shouldDelete = !didDelete
                didDelete = true
                lock.unlock()
                if shouldDelete { try? FileManager.default.removeItem(at: url) }
            }
        }
        let deleter = DeleteBox()
        do {
            _ = try await TransformRunner.run(.zip, on: inputs, options: options) { event in
                if event.fraction != nil { deleter.deleteOnce(doomed) }
            }
            XCTFail("zip succeeded after an input vanished mid-run")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(doomed.lastPathComponent),
                          "error should name the deleted file, got: \(error.localizedDescription)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [],
                       "failed zip left a partial archive")
    }

    // MARK: - Multi-input transforms must not silently drop corrupt members

    func testGIFAndPDFCombinationFailWhenAnyInputIsUnreadable() async throws {
        let root = try makeFolder()
        let validImage = root.appendingPathComponent("valid image.png")
        let corruptImage = root.appendingPathComponent("zero byte image.png")
        try writeImage(validImage)
        try Data().write(to: corruptImage)
        let gifOut = root.appendingPathComponent("gif", isDirectory: true)
        try FileManager.default.createDirectory(at: gifOut, withIntermediateDirectories: true)
        var gifOptions = TransformRunner.Options()
        gifOptions.folder = gifOut
        do {
            _ = try await TransformRunner.run(.makeGIF, on: [validImage, corruptImage], options: gifOptions)
            XCTFail("makeGIF silently dropped an unreadable frame")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(corruptImage.lastPathComponent),
                          "GIF error should name the unreadable file, got: \(error.localizedDescription)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: gifOut.path), [])

        let validPDF = root.appendingPathComponent("valid document.pdf")
        let corruptPDF = root.appendingPathComponent("zero byte document.pdf")
        try writePDF(validPDF)
        try Data().write(to: corruptPDF)
        let pdfOut = root.appendingPathComponent("pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfOut, withIntermediateDirectories: true)
        var pdfOptions = TransformRunner.Options()
        pdfOptions.folder = pdfOut
        do {
            _ = try await TransformRunner.run(.combinePDF, on: [validPDF, corruptPDF], options: pdfOptions)
            XCTFail("combinePDF silently dropped an unreadable document")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(corruptPDF.lastPathComponent),
                          "PDF error should name the unreadable file, got: \(error.localizedDescription)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: pdfOut.path), [])
    }

    // MARK: - Maximum-length Unicode names still produce writable names

    func testImageTransformOutputsAndDropRecipeOutputsStayWithinFilenameLimits() async throws {
        let root = try makeFolder()
        let source = root.appendingPathComponent(longBaseName() + ".png")
        try writeImage(source)
        XCTAssertLessThanOrEqual(source.lastPathComponent.utf8.count, 255)

        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = TransformRunner.Options()
        options.folder = out
        options.resizeWidth = 24
        options.resizeHeight = 24

        for kind in [TransformKind.resizeImage, .rotateImage, .stripMetadata] {
            do {
                let result = try await TransformRunner.run(kind, on: [source], options: options)
                let name = result.outputs[0].lastPathComponent
                XCTAssertLessThanOrEqual(name.utf8.count, 255, "\(kind) wrote an overlong filename")
                XCTAssertTrue(FileManager.default.fileExists(atPath: result.outputs[0].path))
            } catch {
                XCTFail("\(kind) failed for a bounded long-name output: \(error.localizedDescription)")
            }
        }

        let recipeDest = root.appendingPathComponent("recipe", isDirectory: true)
        try FileManager.default.createDirectory(at: recipeDest, withIntermediateDirectories: true)
        let recipe = DropRecipe(name: "Long names", maxEdge: 64, outputFormat: .jpeg, quality: 0.8,
                                suffix: "-web", destinationPath: recipeDest.path)
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: DropRecipeInput.stage([source]))
        XCTAssertTrue(plan.canRun)
        let summary = await DropRecipeRunner.execute(plan: plan)
        XCTAssertEqual(summary.succeededCount, 1, "drop recipe failed on a maximum-length Unicode name")
        let outputs = try FileManager.default.contentsOfDirectory(atPath: recipeDest.path)
        XCTAssertEqual(outputs.count, 1)
        XCTAssertLessThanOrEqual(outputs[0].utf8.count, 255)
    }

    func testPDFTransformOutputsStayWithinFilenameLimits() async throws {
        let root = try makeFolder()
        let source = root.appendingPathComponent(longBaseName() + ".pdf")
        try writePDF(source, pages: 1)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = TransformRunner.Options()
        options.folder = out
        options.pageRanges = "1"

        for kind in [TransformKind.splitPDF, .compressPDF, .stripMetadata] {
            let result = try await TransformRunner.run(kind, on: [source], options: options)
            for output in result.outputs {
                XCTAssertLessThanOrEqual(output.lastPathComponent.utf8.count, 255,
                                         "\(kind) wrote an overlong filename")
                XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
            }
        }
    }
}

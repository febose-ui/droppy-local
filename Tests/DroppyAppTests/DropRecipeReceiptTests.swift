import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
final class DropRecipeReceiptTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testReceiptTextAndCSVArePrivatePortableAndMarkAmbiguity() throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("Source A", isDirectory: true)
        let srcB = root.appendingPathComponent("Source B", isDirectory: true)
        let dest = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let recipe = DropRecipe(
            name: "Web = Batch\nRecipe",
            maxEdge: 1200,
            outputFormat: .jpeg,
            quality: 0.8,
            suffix: "-web",
            destinationPath: dest.path
        )
        let photoA = srcA.appendingPathComponent("photo.png")
        let photoB = srcB.appendingPathComponent("photo.png")
        let unicodeSource = srcA.appendingPathComponent("café são.png")
        let out1 = dest.appendingPathComponent("photo-web.jpg")
        let out2 = dest.appendingPathComponent("photo-web-2.jpg")
        let outUnicode = dest.appendingPathComponent("café são-web.jpg")

        let reports = [
            report("photo.png", source: photoA,
                   status: .succeeded(outputURL: out1, width: 100, height: 80)),
            report("photo.png", source: photoB,
                   status: .succeeded(outputURL: out2, width: 90, height: 90)),
            report("café são.png", source: unicodeSource,
                   status: .succeeded(outputURL: outUnicode, width: 64, height: 64)),
            report("=formula.png", source: srcA.appendingPathComponent("=formula.png"),
                   status: .failed(reason: "=HYPERLINK(\"http://example.invalid\")")),
            report("notes.txt", source: srcA.appendingPathComponent("notes.txt"),
                   status: .skipped(reason: DropRecipeSkipReason.folder.message)),
            report("cancelled.png", source: srcA.appendingPathComponent("cancelled.png"), status: .cancelled),
            report("pending.png", source: srcA.appendingPathComponent("pending.png"), status: .notAttempted),
            report("unknown.png", source: srcA.appendingPathComponent("unknown.png"), status: .unconfirmed),
        ]
        let record = batch(recipe: recipe, reports: reports, inputCount: reports.count + 3,
                           unapprovedReadyCount: 2, completion: .interrupted)
        let receipt = DropRecipeBatchReceipt(batch: record, recordSource: "archive")

        XCTAssertEqual(receipt.rows.filter { $0.source == "photo.png" }.count, 2,
                       "same basenames remain distinct rows")
        XCTAssertEqual(receipt.rows.filter { $0.output == "photo-web-2.jpg" }.first?.renamed, true)
        XCTAssertEqual(receipt.rows.filter { $0.output == "photo-web.jpg" }.first?.renamed, false)
        XCTAssertEqual(receipt.counts.unrecordedReports, 3)
        XCTAssertEqual(receipt.counts.unapprovedReady, 2)

        let text = receipt.content(format: .text)
        let csv = receipt.content(format: .csv)
        for content in [text, csv] {
            XCTAssertFalse(content.contains(root.path), "receipt must not expose absolute paths")
            XCTAssertFalse(content.contains(srcA.path))
            XCTAssertFalse(content.contains(srcB.path))
            XCTAssertFalse(content.contains(dest.path))
            XCTAssertFalse(content.contains("file://"))
        }
        XCTAssertTrue(text.contains("record_source=archive"))
        XCTAssertTrue(text.contains("status=interrupted"))
        XCTAssertTrue(text.contains("recipe_name=Web = Batch\\nRecipe"))
        XCTAssertTrue(text.contains("warning_unrecorded_reports="))
        XCTAssertTrue(text.contains("warning_unapproved_ready="))
        XCTAssertTrue(text.contains("warning_files_not_checked="))
        XCTAssertTrue(text.contains("outcome=completed"))
        XCTAssertTrue(text.contains("outcome=failed"))
        XCTAssertTrue(text.contains("outcome=skipped"))
        XCTAssertTrue(text.contains("outcome=cancelled"))
        XCTAssertTrue(text.contains("outcome=not_run"))
        XCTAssertTrue(text.contains("outcome=unconfirmed"))
        XCTAssertTrue(text.contains("verification=not_checked"))
        XCTAssertTrue(text.contains("café"))
        XCTAssertTrue(csv.hasPrefix("record_type,key,value,source,output,outcome,detail,renamed,count,verification\n"))
        XCTAssertTrue(csv.contains("\"'=HYPERLINK(\"\"http://example.invalid\"\")\""))
        XCTAssertTrue(csv.contains("\"'=formula.png\""))
        XCTAssertTrue(csv.contains("café"))
        let csvLines = csv.components(separatedBy: "\n").filter { !$0.isEmpty }
        XCTAssertTrue(csvLines.allSatisfy { $0.components(separatedBy: ",").count == 10 },
                      "fixture CSV fields contain no commas, so every row keeps ten columns")
        XCTAssertFalse(csv.contains("\n\n"))
    }

    func testReceiptMarksSummarizedSkipsLegacyTruncationAndUnrecordedRowsHonestly() throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let recipe = DropRecipe(name: "Part", maxEdge: 800, outputFormat: .png,
                                quality: 0.9, suffix: "", destinationPath: dest.path)

        let summarizedReports = (0..<495).map { index in
            report("part-\(index).png", source: root.appendingPathComponent("part-\(index).png"),
                   status: .notAttempted)
        }
        let summarized = batch(recipe: recipe, reports: summarizedReports, inputCount: 500,
                               summarizedSkips: [.folder: 3, .missing: 2], completion: .interrupted)
        let summarizedReceipt = DropRecipeBatchReceipt(batch: summarized)
        XCTAssertEqual(summarizedReceipt.counts.summarizedSkips, 5)
        XCTAssertEqual(summarizedReceipt.counts.skipped, 5)
        XCTAssertEqual(summarizedReceipt.counts.unrecordedReports, 0)
        XCTAssertTrue(summarizedReceipt.rows.contains {
            $0.kind == .skipSummary && $0.detail == DropRecipeSkipReason.folder.rawValue && $0.count == 3
        })
        XCTAssertTrue(summarizedReceipt.rows.contains {
            $0.kind == .skipSummary && $0.detail == DropRecipeSkipReason.missing.rawValue && $0.count == 2
        })
        XCTAssertFalse(summarizedReceipt.content(format: .text).contains("warning_legacy_truncation="))

        let legacyReports = (0..<500).map { index in
            report("legacy-\(index).png", source: root.appendingPathComponent("legacy-\(index).png"),
                   status: .notAttempted)
        }
        let legacy = batch(recipe: recipe, reports: legacyReports, omitInputCount: true,
                           completion: .interrupted)
        let legacyReceipt = DropRecipeBatchReceipt(batch: legacy)
        XCTAssertTrue(legacy.mayBeLegacyTruncated)
        XCTAssertEqual(legacyReceipt.rows.count, 500)
        let legacyText = legacyReceipt.content(format: .text)
        XCTAssertTrue(legacyText.contains("warning_legacy_truncation="))
        XCTAssertTrue(legacyText.contains("may be incomplete"))
        XCTAssertTrue(legacyReceipt.content(format: .csv).contains("\"legacy_truncation\""))
    }

    func testReceiptFileCheckIsExplicitAndNeverCallsMissingOrReplacedVerified() throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Sources", isDirectory: true)
        let dest = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let okSource = src.appendingPathComponent("ok.png")
        let failedSource = src.appendingPathComponent("failed.png")
        let pendingSource = src.appendingPathComponent("pending.png")
        try writeImage(to: okSource, width: 32, height: 32, color: .systemBlue)
        try writeImage(to: failedSource, width: 32, height: 32, color: .systemGreen)
        try writeImage(to: pendingSource, width: 32, height: 32, color: .systemOrange)

        let okOutput = dest.appendingPathComponent("ok-web.jpg")
        let replacedOutput = dest.appendingPathComponent("replaced-web.jpg")
        let goneOutput = dest.appendingPathComponent("gone-web.jpg")
        try writeImage(to: okOutput, width: 16, height: 16, type: .jpeg, color: .systemMint)
        try writeImage(to: replacedOutput, width: 16, height: 16, type: .jpeg, color: .systemMint)
        let replacedIdentity = FileIdentity.current(for: replacedOutput)
        try FileManager.default.removeItem(at: replacedOutput)
        try writeImage(to: replacedOutput, width: 16, height: 16, type: .jpeg, color: .systemRed)

        let recipe = DropRecipe(name: "Check", maxEdge: 100, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: dest.path)
        let reports = [
            report("ok.png", source: okSource,
                   status: .succeeded(outputURL: okOutput, width: 16, height: 16),
                   outputIdentity: FileIdentity.current(for: okOutput)),
            report("replaced.png", source: src.appendingPathComponent("replaced.png"),
                   status: .succeeded(outputURL: replacedOutput, width: 16, height: 16),
                   outputIdentity: replacedIdentity),
            report("gone.png", source: src.appendingPathComponent("gone.png"),
                   status: .succeeded(outputURL: goneOutput, width: 16, height: 16),
                   outputIdentity: nil),
            report("failed.png", source: failedSource, status: .failed(reason: "x"),
                   sourceIdentity: FileIdentity.current(for: failedSource)),
            report("pending.png", source: pendingSource, status: .notAttempted,
                   sourceIdentity: FileIdentity.current(for: pendingSource)),
        ]
        let record = batch(recipe: recipe, reports: reports, completion: .interrupted)
        let hashesBefore = try [okOutput, replacedOutput, failedSource, pendingSource].reduce(into: [URL: String]()) {
            $0[$1] = try sha256($1)
        }

        final class FSBox: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }
        let fs = FSBox()
        DropRecipeFS.setAccessProbe { _ in fs.inc() }
        let unchecked = DropRecipeBatchReceipt(batch: record)
        _ = unchecked.content(format: .text)
        _ = unchecked.content(format: .csv)
        XCTAssertEqual(fs.value(), 0, "building or rendering a receipt must not scan files")
        XCTAssertTrue(unchecked.rows.allSatisfy {
            $0.verification == .notChecked || $0.verification == .notApplicable
        })
        XCTAssertTrue(unchecked.warnings.contains { $0.key == "files_not_checked" })

        let snapshot = DropRecipeHistoryVerification.inspectBatch(record)
        XCTAssertGreaterThan(fs.value(), 0, "the explicit check is the only file scan")
        DropRecipeFS.setAccessProbe(nil)
        let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let checked = DropRecipeBatchReceipt(batch: record, liveSnapshot: snapshot, checkedAt: checkedAt)
        XCTAssertEqual(checked.rows.first { $0.output == "ok-web.jpg" }?.verification, .verifiedNow)
        XCTAssertEqual(checked.rows.first { $0.output == "replaced-web.jpg" }?.verification, .replacedNow)
        XCTAssertEqual(checked.rows.first { $0.output == "gone-web.jpg" }?.verification, .missingNow)
        XCTAssertEqual(checked.rows.first { $0.source == "failed.png" }?.verification, .verifiedNow)
        XCTAssertEqual(checked.rows.first { $0.source == "pending.png" }?.verification, .verifiedNow)
        let checkedText = checked.content(format: .text)
        XCTAssertTrue(checkedText.contains("verification_scope=explicit_user_check"))
        XCTAssertTrue(checkedText.contains("files_checked_at="))
        XCTAssertFalse(checked.warnings.contains { $0.key == "files_not_checked" })
        for (url, hash) in hashesBefore {
            XCTAssertEqual(try sha256(url), hash, "receipt checks must not mutate outputs or sources")
        }
    }

    func testReceiptRequestFollowsArchiveGenerationAcrossRestartAndIOIsExplicit() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Receipt", maxEdge: 640, outputFormat: .jpeg,
                                quality: 0.75, suffix: "-r", destinationPath: nil)
        let record = batch(recipe: recipe, reports: [
            report("one.png", status: .succeeded(
                outputURL: URL(fileURLWithPath: "/tmp/one-r.jpg"), width: 10, height: 10)),
            report("two.png", status: .failed(reason: "nope")),
        ], completion: .cancelled)
        try writeArchive([record], to: archive)

        let store1 = DropRecipeHistoryStore(fileURL: archive)
        await store1.ensureLoaded()
        XCTAssertEqual(store1.batches, [record])
        let request = DropRecipeReceiptRequest.archive(record, revision: store1.archiveRevision)
        XCTAssertTrue(request.isCurrent(in: store1))

        let store2 = DropRecipeHistoryStore(fileURL: archive)
        await store2.ensureLoaded()
        XCTAssertEqual(store2.batches, [record])
        XCTAssertTrue(request.isCurrent(in: store2), "a relaunch reloads the same archive generation")
        XCTAssertEqual(
            DropRecipeBatchReceipt(batch: request.batch, recordSource: "archive"),
            DropRecipeBatchReceipt(batch: record, recordSource: "archive")
        )

        await store1.clearAll()
        XCTAssertFalse(request.isCurrent(in: store1), "Clear All invalidates an open archive receipt")

        let pasteboard = TestDefaults.pasteboard()
        let content = DropRecipeBatchReceipt(batch: record).content(format: .text)
        XCTAssertTrue(DropRecipeReceiptIO.copy(content, pasteboard: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), content)

        let saved = root.appendingPathComponent(DropRecipeReceiptIO.fileName(batchID: record.id, format: .csv))
        try DropRecipeReceiptIO.write(DropRecipeBatchReceipt(batch: record).content(format: .csv), to: saved)
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8),
                       DropRecipeBatchReceipt(batch: record).content(format: .csv))
        XCTAssertTrue(saved.lastPathComponent.hasSuffix(".csv"))
    }

    func testReceiptSaveBoundaryRefusesStaleSuspendedChooserAndCollision() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let dest = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let kept = dest.appendingPathComponent("kept-web.jpg")
        try writeImage(to: kept, width: 16, height: 16, type: .jpeg, color: .systemMint)
        let recipe = DropRecipe(name: "Guard", maxEdge: 640, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: dest.path)
        let record = batch(recipe: recipe, reports: [
            report("kept.png", source: root.appendingPathComponent("kept.png"),
                   status: .succeeded(outputURL: kept, width: 16, height: 16),
                   outputIdentity: FileIdentity.current(for: kept)),
            report("failed.png", source: root.appendingPathComponent("failed.png"),
                   status: .failed(reason: "denied")),
            report("pending.png", source: root.appendingPathComponent("pending.png"),
                   status: .notAttempted),
        ], unapprovedReadyCount: 1, completion: .interrupted)
        try writeArchive([record], to: archive)
        let store = DropRecipeHistoryStore(fileURL: archive)
        await store.ensureLoaded()
        let request = DropRecipeReceiptRequest.archive(record, revision: store.archiveRevision)
        XCTAssertTrue(request.isCurrent(in: store))
        let expectedText = DropRecipeBatchReceipt(batch: record, recordSource: "archive")
            .content(format: .text)
        let expectedCSV = DropRecipeBatchReceipt(batch: record, recordSource: "archive")
            .content(format: .csv)

        let cancelled = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil, checkedAt: nil,
            format: .text) { nil }
        XCTAssertEqual(cancelled, .cancelled)

        let savedText = root.appendingPathComponent("saved.txt")
        let written = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil, checkedAt: nil,
            format: .text) { savedText }
        XCTAssertEqual(written, .written(savedText))
        XCTAssertEqual(try String(contentsOf: savedText, encoding: .utf8), expectedText)

        let savedCSV = root.appendingPathComponent("saved.csv")
        let writtenCSV = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil, checkedAt: nil,
            format: .csv) { savedCSV }
        XCTAssertEqual(writtenCSV, .written(savedCSV))
        XCTAssertEqual(try String(contentsOf: savedCSV, encoding: .utf8), expectedCSV)

        let taken = root.appendingPathComponent("taken.txt")
        try "ORIGINAL".write(to: taken, atomically: true, encoding: .utf8)
        let collision = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil, checkedAt: nil,
            format: .text) { taken }
        XCTAssertEqual(collision, .collision)
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "ORIGINAL")

        let staleURL = root.appendingPathComponent("stale.txt")
        let stale = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil, checkedAt: nil,
            format: .text) {
                await store.clearAll()
                return staleURL
            }
        XCTAssertEqual(stale, .stale)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleURL.path))
        XCTAssertFalse(request.isCurrent(in: store))

        let sink = TestDefaults.pasteboard()
        XCTAssertTrue(DropRecipeReceiptIO.copy(expectedText, pasteboard: sink))
        XCTAssertEqual(sink.string(forType: .string), expectedText)
    }

    func testReceiptPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Receipt Preview", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: nil)
        let record = batch(recipe: recipe, reports: [
            report("alpha.png", status: .succeeded(
                outputURL: URL(fileURLWithPath: "/tmp/alpha-web.jpg"), width: 20, height: 20)),
            report("beta.png", status: .failed(reason: "denied")),
            report("gamma.png", status: .notAttempted),
            report("delta.png", status: .unconfirmed),
        ], inputCount: 6, unapprovedReadyCount: 2, completion: .interrupted)
        try writeArchive([record], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let request = DropRecipeReceiptRequest.archive(record, revision: history.archiveRevision)

        let (window, host) = hostOffscreen(
            DropRecipeReceiptPreviewView(historyStore: history, request: request),
            size: CGSize(width: 560, height: 640)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("receipt-preview-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("receipt-preview-pt.png"))
        }
    }

    func testUncheckedJobReceiptDoesNotClaimEmptySnapshotMapIsACheck() throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("Folder A", isDirectory: true)
        let srcB = root.appendingPathComponent("Folder B", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        let recipe = DropRecipe(name: "Duplicate job", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: nil)
        let first = batch(recipe: recipe, reports: [
            report("duplicate.png", source: srcA.appendingPathComponent("duplicate.png"),
                   status: .failed(reason: "write failed"))
        ])
        let second = batch(recipe: recipe, reports: [
            report("duplicate.png", source: srcB.appendingPathComponent("duplicate.png"),
                   status: .failed(reason: "write failed"))
        ], finishedAt: Date(timeIntervalSince1970: 1_700_000_060), jobID: first.id, jobPartIndex: 2)
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: first, in: [first, second]))

        let unchecked = DropRecipeJobReceipt(members: members, liveSnapshots: [:],
                                             checkedAt: nil, recordSource: "archive")
        XCTAssertFalse(unchecked.checkedFiles,
                       "a fresh job receipt must not claim file verification before the explicit check")
        XCTAssertNil(unchecked.checkedAt)
        XCTAssertTrue(unchecked.warnings.contains { $0.key == "files_not_checked" })
        XCTAssertTrue(unchecked.parts.flatMap(\.rows).allSatisfy { $0.verification == .notChecked })
        let text = unchecked.content(format: .text)
        XCTAssertTrue(text.contains("verification_scope=none"))
        XCTAssertFalse(text.contains("verification_scope=explicit_user_check"))

        let focus = DropRecipeReceiptRowFocus(batchID: second.id, reportID: second.reports[0].id)
        let jobRequest = DropRecipeReceiptRequest.job(root: members[0], members: Array(members.dropFirst()),
                                                      revision: 0, focusing: focus)
        let focused = try XCTUnwrap(jobRequest.focusedRow())
        XCTAssertEqual(focused.row.key, "p2-001")
        XCTAssertEqual(focused.row.source, "duplicate.png (2)")
        let jobText = DropRecipeJobReceipt(members: members, recordSource: "archive").content(format: .text)
        let focusedLine = try XCTUnwrap(DropRecipeReceiptRowLocator.lineRange(
            in: jobText, row: focused.row, format: .text))
        XCTAssertTrue(String(jobText[focusedLine]).hasPrefix("p2-001.file "))
    }

    func testDuplicateSearchRowReceiptFocusResolvesExactRowAcrossRelaunch() async throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("Folder A", isDirectory: true)
        let srcB = root.appendingPathComponent("Folder B", isDirectory: true)
        let outA = root.appendingPathComponent("Out A", isDirectory: true)
        let outB = root.appendingPathComponent("Out B", isDirectory: true)
        for folder in [srcA, srcB, outA, outB] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let duplicateA = srcA.appendingPathComponent("duplicate.png")
        let duplicateB = srcB.appendingPathComponent("duplicate.png")
        let siblingSource = srcB.appendingPathComponent("sibling.png")
        let outputA = outA.appendingPathComponent("duplicate-web.jpg")
        let siblingOutput = outB.appendingPathComponent("sibling-web.jpg")
        try writeImage(to: duplicateA, width: 80, height: 80, color: .systemBlue)
        try writeImage(to: duplicateB, width: 80, height: 80, color: .systemPurple)
        try writeImage(to: siblingSource, width: 80, height: 80, color: .systemOrange)
        try writeImage(to: outputA, width: 40, height: 40, type: .jpeg, color: .systemGreen)
        try writeImage(to: siblingOutput, width: 32, height: 32, type: .jpeg, color: .systemYellow)
        let recipe = DropRecipe(name: "Row focus", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: outB.path)
        let completedA = report("duplicate.png", source: duplicateA,
                                status: .succeeded(outputURL: outputA, width: 40, height: 40),
                                sourceIdentity: FileIdentity.current(for: duplicateA),
                                outputIdentity: FileIdentity.current(for: outputA))
        let sibling = report("sibling.png", source: siblingSource,
                             status: .succeeded(outputURL: siblingOutput, width: 32, height: 32),
                             sourceIdentity: FileIdentity.current(for: siblingSource),
                             outputIdentity: FileIdentity.current(for: siblingOutput))
        let failedB = report("duplicate.png", source: duplicateB,
                             status: .failed(reason: "write failed"),
                             sourceIdentity: FileIdentity.current(for: duplicateB))
        let batchA = batch(recipe: recipe, reports: [completedA])
        let batchB = batch(recipe: recipe, reports: [sibling, failedB],
                           finishedAt: Date(timeIntervalSince1970: 1_700_000_060))
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try writeArchive([batchA, batchB], to: archive)

        let firstHistory = DropRecipeHistoryStore(fileURL: archive)
        await firstHistory.ensureLoaded()
        let results = DropRecipeRecentSearch.search(batches: firstHistory.batches, query: "duplicate")
        XCTAssertEqual(results.totalMatchCount, 2)
        let matches = results.groups.flatMap(\.matches)
        let failedMatch = try XCTUnwrap(matches.first {
            $0.batchID == batchB.id && $0.report.id == failedB.id && $0.outcome == .failed
        })
        XCTAssertTrue(matches.contains { $0.batchID == batchA.id && $0.report.id == completedA.id && $0.outcome == .completed })

        let request = DropRecipeReceiptRequest.archive(
            batchB, revision: firstHistory.archiveRevision, focusing: failedMatch.report.id)
        XCTAssertEqual(request.rowFocus?.batchID, batchB.id)
        XCTAssertEqual(request.rowFocus?.reportID, failedB.id)
        let focused = try XCTUnwrap(request.focusedRow())
        XCTAssertEqual(focused.report, failedB)
        XCTAssertEqual(focused.row.key, "002")
        XCTAssertEqual(focused.row.outcome, .failed)
        XCTAssertEqual(focused.row.source, "duplicate.png")

        let uncheckedText = DropRecipeBatchReceipt(batch: batchB, recordSource: "archive").content(format: .text)
        let uncheckedLine = try XCTUnwrap(DropRecipeReceiptRowLocator.lineRange(
            in: uncheckedText, row: focused.row, format: .text))
        XCTAssertTrue(String(uncheckedText[uncheckedLine]).hasPrefix("002.file "))
        XCTAssertTrue(String(uncheckedText[uncheckedLine]).contains("outcome=failed"))
        let uncheckedCSV = DropRecipeBatchReceipt(batch: batchB, recordSource: "archive").content(format: .csv)
        let csvLine = try XCTUnwrap(DropRecipeReceiptRowLocator.lineRange(
            in: uncheckedCSV, row: focused.row, format: .csv))
        XCTAssertTrue(String(uncheckedCSV[csvLine]).hasPrefix("\"file\",\"002\""))

        let reopened = DropRecipeHistoryStore(fileURL: archive)
        await reopened.ensureLoaded()
        XCTAssertEqual(Set(reopened.batches.map(\.id)), [batchA.id, batchB.id])
        XCTAssertTrue(request.isCurrent(in: reopened))
        let relaunchedFocus = try XCTUnwrap(request.focusedRow())
        XCTAssertEqual(relaunchedFocus.row.key, "002")
        XCTAssertEqual(relaunchedFocus.report, failedB)

        try FileManager.default.removeItem(at: duplicateB)
        let snapshot = DropRecipeHistoryVerification.inspectBatch(batchB)
        let checkedFocus = try XCTUnwrap(request.focusedRow(liveSnapshots: [batchB.id: snapshot]))
        XCTAssertEqual(checkedFocus.row.verification, .missingNow)
        let checkedRows = DropRecipeBatchReceipt.rows(for: batchB, liveSnapshot: snapshot)
        XCTAssertEqual(checkedRows.first?.key, "001")
        XCTAssertEqual(checkedRows.first?.verification, .verifiedNow,
                       "the unchanged sibling must not inherit the missing file's state")
        let checkedText = DropRecipeBatchReceipt(
            batch: batchB, liveSnapshot: snapshot, checkedAt: Date(), recordSource: "archive"
        ).content(format: .text)
        let checkedLine = try XCTUnwrap(DropRecipeReceiptRowLocator.lineRange(
            in: checkedText, row: checkedFocus.row, format: .text))
        XCTAssertTrue(String(checkedText[checkedLine]).contains("verification=missing_now"))

        await reopened.clearAll()
        XCTAssertFalse(request.isCurrent(in: reopened))
    }

    func testFocusedReceiptPreviewScrollsAndHighlightsExactRowOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Focused rows", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-web", destinationPath: nil)
        let reports = (0..<90).map { index in
            report(String(format: "row-%03d.png", index), status: .failed(reason: "write failed"))
        }
        let target = reports[72]
        let record = batch(recipe: recipe, reports: reports)
        try writeArchive([record], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let request = DropRecipeReceiptRequest.archive(record, revision: history.archiveRevision, focusing: target.id)
        let focusedRow = try XCTUnwrap(request.focusedRow()?.row)
        let content = DropRecipeBatchReceipt(batch: record, recordSource: "archive").content(format: .text)
        let lineRange = try XCTUnwrap(DropRecipeReceiptRowLocator.lineRange(
            in: content, row: focusedRow, format: .text))
        let nsRange = NSRange(lineRange, in: content)

        let (window, host) = hostOffscreen(
            DropRecipeReceiptPreviewView(historyStore: history, request: request),
            size: CGSize(width: 560, height: 430)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "focused receipt preview must stay offscreen")
        let textView = try XCTUnwrap(findTextView(in: host))
        XCTAssertEqual(textView.string, content)
        var effectiveRange = NSRange()
        XCTAssertNotNil(textView.textStorage?.attribute(.backgroundColor, at: nsRange.location,
                                                        effectiveRange: &effectiveRange),
                        "the exact receipt row should be visibly marked")
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: nsRange, actualCharacterRange: nil)
        var rowRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
        rowRect = rowRect.offsetBy(dx: textView.textContainerInset.width,
                                   dy: textView.textContainerInset.height)
        XCTAssertTrue(textView.visibleRect.intersects(rowRect),
                      "focused row \(focusedRow.key) should be scrolled into view")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("receipt-focused-row.png"))
        }
    }

    func testJobReceiptCombinesOnlyProvenPartsAndKeepsCountsHonest() throws {
        let root = try makeFolder()
        let recipe = DropRecipe(name: "Multipart", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Root part: 500 completed, one ready file deferred (unapproved remainder).
        let rootPart = batch(recipe: recipe,
                             reports: (0..<500).map {
                                 report("p1-\($0).png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/p1-\($0)-w.jpg"),
                                     width: 10, height: 10))
                             },
                             inputCount: 500, unapprovedReadyCount: 1,
                             finishedAt: t0)
        // Continuation part approved from the saved draft after restart.
        let second = batch(recipe: recipe,
                           reports: [report("p2-last.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/p2-last-w.jpg"),
                               width: 10, height: 10))],
                           inputCount: 1, unapprovedReadyCount: 0,
                           finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                           jobPartIndex: 2)
        // Unrelated same-recipe batches must never join the job.
        let unrelatedSameRecipe = batch(recipe: recipe,
                                        reports: [report("other.png", status: .succeeded(
                                            outputURL: URL(fileURLWithPath: "/tmp/other-w.jpg"),
                                            width: 10, height: 10))],
                                        finishedAt: t0.addingTimeInterval(30))
        let foreignRoot = batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(10))
        let foreignContinuation = batch(recipe: recipe, reports: [],
                                        finishedAt: t0.addingTimeInterval(20), jobID: foreignRoot.id)
        // A continuation whose root left Recent cannot prove its job.
        let orphan = batch(recipe: recipe, reports: [],
                           finishedAt: t0.addingTimeInterval(40), jobID: UUID())

        let archive = [rootPart, second, unrelatedSameRecipe, foreignRoot, foreignContinuation, orphan]
        XCTAssertEqual(DropRecipeJobReceipt.members(for: rootPart, in: archive), [rootPart, second])
        XCTAssertEqual(DropRecipeJobReceipt.members(for: second, in: archive), [rootPart, second],
                       "opening the receipt from any member resolves the same canonical job")
        XCTAssertNil(DropRecipeJobReceipt.members(for: unrelatedSameRecipe, in: archive))
        XCTAssertNil(DropRecipeJobReceipt.members(for: orphan, in: archive),
                     "a dangling jobID stays an honest single receipt")
        XCTAssertEqual(DropRecipeJobReceipt.members(for: foreignContinuation, in: archive),
                       [foreignRoot, foreignContinuation],
                       "a foreign job resolves only its own members")
        XCTAssertEqual(DropRecipeJobReceipt.members(for: foreignRoot, in: archive), [foreignRoot, foreignContinuation])

        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: archive))
        let job = DropRecipeJobReceipt(members: members, recordSource: "archive")
        XCTAssertEqual(job.jobID, rootPart.id)
        XCTAssertEqual(job.status, "complete")
        XCTAssertEqual(job.partCount, 2)
        XCTAssertEqual(job.counts.completed, 501)
        XCTAssertEqual(job.counts.inputCount, 501)
        XCTAssertEqual(job.counts.unapprovedReady, 0,
                       "only the terminal part's remainder counts; the deferred file completed in part 2")
        XCTAssertEqual(job.parts.count, 2)
        XCTAssertEqual(job.parts[0].rows.filter { $0.kind == .file }.count, 500)
        XCTAssertEqual(job.parts[1].rows.filter { $0.kind == .file }.count, 1)
        XCTAssertTrue(job.parts[0].rows.contains { $0.kind == .unapproved },
                      "the first part's deferred remainder stays a distinct unapproved row")
        XCTAssertFalse(job.parts[0].rows.contains {
            $0.kind == .file && $0.outcome == .completed && $0.source == "p2-last.png"
        }, "the deferred file is never counted as a completed output of part 1")
        XCTAssertTrue(job.parts.allSatisfy { part in
            part.rows.allSatisfy { $0.key.hasPrefix("p\(part.index)-") }
        })

        let text = job.content(format: .text)
        let csv = job.content(format: .csv)
        for content in [text, csv] {
            XCTAssertFalse(content.contains(root.path), "job receipt must not expose absolute paths")
            XCTAssertFalse(content.contains("file://"))
            XCTAssertFalse(content.contains("other.png"), "unrelated same-recipe batch is excluded")
        }
        XCTAssertTrue(text.contains("droppy_job_receipt=1"))
        XCTAssertTrue(text.contains("job_root_batch_id=\(rootPart.id.uuidString)"))
        XCTAssertTrue(text.contains("job_status=complete"))
        XCTAssertTrue(text.contains("job_parts=2"))
        XCTAssertTrue(text.contains("part_1_begin"))
        XCTAssertTrue(text.contains("part_2_begin"))
        XCTAssertTrue(text.contains("inputs=501"))
        XCTAssertTrue(text.contains("completed=501"))
        XCTAssertTrue(text.contains("unapproved_ready=0"))
        XCTAssertTrue(csv.contains("\"p1.batch_id\""))
        XCTAssertTrue(csv.contains("\"p2.batch_id\""))
        XCTAssertTrue(csv.contains("\"p1-001\""))
        XCTAssertTrue(csv.contains("\"p2-001\""))
        XCTAssertTrue(text.contains("p1-001.file"))
        XCTAssertTrue(text.contains("p2-001.file"))
        XCTAssertFalse(text.contains("warning_job_incomplete="))
    }

    func testJobReceiptStaysIncompleteForCancelledPartOrRemainingRemainder() throws {
        let recipe = DropRecipe(name: "Multipart", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        let cancelled = batch(recipe: recipe,
                              reports: [report("b.png", status: .cancelled)],
                              unapprovedReadyCount: 2,
                              completion: .cancelled,
                              finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id)
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: [rootPart, cancelled]))
        let job = DropRecipeJobReceipt(members: members)
        XCTAssertEqual(job.status, "incomplete")
        XCTAssertEqual(job.counts.unapprovedReady, 2, "the terminal cancelled part's remainder stays unapproved")
        XCTAssertTrue(job.warnings.contains { $0.key == "job_incomplete" })
        XCTAssertTrue(job.content(format: .text).contains("job_status=incomplete"))
        XCTAssertTrue(job.content(format: .csv).contains("\"job_incomplete\""))

        // A clean terminal part with ready files still unapproved is incomplete too.
        let pending = batch(recipe: recipe, reports: [], unapprovedReadyCount: 1,
                            finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id)
        let job2 = DropRecipeJobReceipt(members: [rootPart, pending])
        XCTAssertEqual(job2.status, "incomplete")
        XCTAssertEqual(job2.counts.unapprovedReady, 1)
    }

    func testJobReceiptTerminalPartIsLastApprovedNotTimestampMax() throws {
        let recipe = DropRecipe(name: "Tie", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Archived timestamps carry only second precision: a fast part pair can
        // tie. The terminal part must still be the last approved continuation,
        // never the root whose deferred remainder a later part already covered.
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let continuation = batch(recipe: recipe,
                                 reports: [report("b.png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                                 unapprovedReadyCount: 0,
                                 finishedAt: t0, jobID: rootPart.id,
                                 jobPartIndex: 2)
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: [rootPart, continuation]))
        let job = DropRecipeJobReceipt(members: members)
        XCTAssertEqual(members.last?.id, continuation.id)
        XCTAssertEqual(job.status, "complete")
        XCTAssertEqual(job.counts.unapprovedReady, 0)
    }

    /// Reproduction: a three-part job whose two continuations persist in the
    /// same second (iso8601 archive precision) with UUIDs ordered against
    /// approval order. Legacy records carry no trustworthy sequence, so the
    /// receipt must stay honestly incomplete — never guess a terminal part.
    func testJobReceiptSameSecondLegacyContinuationsStayHonestlyAmbiguous() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "SameSecond", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // UUIDs deliberately reversed vs approval order: the true terminal
        // part (index 3, unapproved 0) sorts BEFORE part 2 under uuidString.
        let part3ID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let part2ID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        // Approved second: deferred one more file, covered by part 3.
        let part2 = batch(id: part2ID, recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(0.2), jobID: rootPart.id)
        // Approved third and true terminal: nothing left unapproved.
        let part3 = batch(id: part3ID, recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(0.7), jobID: rootPart.id)
        try writeArchive([rootPart, part2, part3], to: archive)

        // Real decode path: iso8601 collapsates both continuations into one
        // persisted second, so finishedAt ties and uuidString decides order.
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        XCTAssertEqual(history.batches.count, 3)
        let decoded = history.batches.sorted { $0.finishedAt > $1.finishedAt }
        let decodedRoot = try XCTUnwrap(decoded.first { $0.jobID == nil })
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: decodedRoot, in: decoded))
        XCTAssertEqual(members.count, 3)

        let job = DropRecipeJobReceipt(members: members, recordSource: "archive")
        // Legacy ambiguity must never claim completion it cannot prove.
        XCTAssertEqual(job.status, "incomplete",
                       "same-second legacy order cannot prove the terminal part")
        XCTAssertTrue(job.warnings.contains { $0.key == "job_order_ambiguous" },
                      "the receipt must disclose that part order is unproven")
        XCTAssertTrue(job.content(format: .text).contains("warning_job_order_ambiguous="))
        XCTAssertTrue(job.content(format: .csv).contains("\"job_order_ambiguous\""))
    }

    /// Same persisted second and reversed UUIDs, but every continuation now
    /// carries its approved `jobPartIndex` through the durable handoff: the
    /// receipt must order by index and prove the true terminal part complete.
    func testJobReceiptSameSecondIndexedContinuationsOrderByApprovedIndex() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Indexed", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // UUIDs reversed vs approval order, exactly like the legacy case.
        let part3ID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let part2ID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        let part2 = batch(id: part2ID, recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(0.2), jobID: rootPart.id,
                          jobPartIndex: 2)
        let part3 = batch(id: part3ID, recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(0.7), jobID: rootPart.id,
                          jobPartIndex: 3)
        try writeArchive([rootPart, part2, part3], to: archive)

        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let decoded = history.batches.sorted { $0.finishedAt > $1.finishedAt }
        let decodedRoot = try XCTUnwrap(decoded.first { $0.jobID == nil })
        XCTAssertEqual(decoded.first { $0.id == part2ID }?.jobPartIndex, 2,
                       "jobPartIndex must survive real archive encode/decode")
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: decodedRoot, in: decoded))
        XCTAssertEqual(members.map(\.id), [rootPart.id, part2ID, part3ID],
                       "indexed order follows approval, not uuidString")

        let job = DropRecipeJobReceipt(members: members, recordSource: "archive")
        XCTAssertEqual(job.status, "complete")
        XCTAssertEqual(job.counts.unapprovedReady, 0)
        XCTAssertFalse(job.warnings.contains { $0.key == "job_order_ambiguous" },
                       "proven order must not claim ambiguity")
        XCTAssertEqual(DropRecipeJobResultsScope.open(for: decodedRoot, in: decoded)?.members.map(\.id),
                       members.map(\.id), "scope and receipt share the same members")
    }

    /// Indexed order proven but the terminal part genuinely left files
    /// unapproved: incomplete for the real reason, with no ambiguity warning.
    func testJobReceiptIndexedSameSecondIncompleteIsHonestNotAmbiguous() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "IndexedInc", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let part2ID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let part3ID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        let part2 = batch(id: part2ID, recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(0.2), jobID: rootPart.id,
                          jobPartIndex: 2)
        // Terminal part approved but its own run left one file unapproved.
        let part3 = batch(id: part3ID, recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(0.7), jobID: rootPart.id,
                          jobPartIndex: 3)
        try writeArchive([rootPart, part2, part3], to: archive)

        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let decoded = history.batches.sorted { $0.finishedAt > $1.finishedAt }
        let decodedRoot = try XCTUnwrap(decoded.first { $0.jobID == nil })
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: decodedRoot, in: decoded))
        let job = DropRecipeJobReceipt(members: members, recordSource: "archive")
        XCTAssertEqual(job.status, "incomplete")
        XCTAssertTrue(job.warnings.contains { $0.key == "job_incomplete" })
        XCTAssertFalse(job.warnings.contains { $0.key == "job_order_ambiguous" },
                       "indexed order is proven; only the remainder is outstanding")
        XCTAssertEqual(job.counts.unapprovedReady, 1)
    }

    /// Mixed indexed + legacy continuations, duplicate indices, and foreign
    /// job records: none may produce a guessed terminal part.
    func testJobReceiptMixedDuplicateAndForeignIndicesStayUnproven() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Mixed", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        // Mixed: part2 indexed, part3 legacy (pre-index archive record).
        let mixedPart2 = batch(recipe: recipe,
                               reports: [report("b.png", status: .succeeded(
                                   outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                               unapprovedReadyCount: 1,
                               finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                               jobPartIndex: 2)
        let mixedPart3 = batch(recipe: recipe,
                               reports: [report("c.png", status: .succeeded(
                                   outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                               unapprovedReadyCount: 0,
                               finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id)
        // Duplicate: two continuations claim the same approved position.
        let dupPart2 = batch(recipe: recipe,
                             reports: [report("d.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/d-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1,
                             finishedAt: t0.addingTimeInterval(180), jobID: rootPart.id,
                             jobPartIndex: 2)
        let dupPart3 = batch(recipe: recipe,
                             reports: [report("e.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/e-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 0,
                             finishedAt: t0.addingTimeInterval(240), jobID: rootPart.id,
                             jobPartIndex: 2)
        // Foreign: indexed record belonging to a different job must not join.
        let foreignRoot = batch(recipe: recipe,
                                reports: [report("f.png", status: .succeeded(
                                    outputURL: URL(fileURLWithPath: "/tmp/f-w.jpg"), width: 8, height: 8))],
                                finishedAt: t0.addingTimeInterval(300))
        let foreignPart = batch(recipe: recipe,
                                reports: [report("g.png", status: .succeeded(
                                    outputURL: URL(fileURLWithPath: "/tmp/g-w.jpg"), width: 8, height: 8))],
                                unapprovedReadyCount: 0,
                                finishedAt: t0.addingTimeInterval(360), jobID: foreignRoot.id,
                                jobPartIndex: 2)
        try writeArchive([rootPart, mixedPart2, mixedPart3, dupPart2, dupPart3,
                          foreignRoot, foreignPart], to: archive)

        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let decoded = history.batches.sorted { $0.finishedAt > $1.finishedAt }
        let decodedRoot = try XCTUnwrap(decoded.first { $0.id == rootPart.id })
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: decodedRoot, in: decoded))
        XCTAssertEqual(members.count, 5, "foreign job records must not join this job")
        XCTAssertFalse(members.contains { $0.jobID == foreignRoot.id })

        // Mixed legacy+indexed is unproven even though timestamps differ.
        let mixedOnly = Array(members.filter { $0.id != dupPart2.id && $0.id != dupPart3.id })
        let mixedJob = DropRecipeJobReceipt(members: mixedOnly, recordSource: "archive")
        XCTAssertEqual(mixedJob.status, "incomplete")
        XCTAssertTrue(mixedJob.warnings.contains { $0.key == "job_order_ambiguous" },
                      "a single unindexed continuation makes the order unproven")

        // Duplicate indices are unproven too — never pick one as terminal.
        let dupOnly = Array(members.filter { $0.id == rootPart.id || $0.id == dupPart2.id || $0.id == dupPart3.id })
        let dupJob = DropRecipeJobReceipt(members: dupOnly, recordSource: "archive")
        XCTAssertEqual(dupJob.status, "incomplete")
        XCTAssertTrue(dupJob.warnings.contains { $0.key == "job_order_ambiguous" })

        // Foreign job keeps its own proven two-part membership.
        let foreignMembers = try XCTUnwrap(
            DropRecipeJobReceipt.members(for: foreignRoot, in: decoded))
        XCTAssertEqual(foreignMembers.map(\.id), [foreignRoot.id, foreignPart.id])
        let foreignJob = DropRecipeJobReceipt(members: foreignMembers, recordSource: "archive")
        XCTAssertEqual(foreignJob.status, "complete",
                       "a fully indexed foreign job is unaffected by this job's ambiguity")
    }

    /// Reproduction through the real removal path: `DropRecipeHistoryStore.remove`
    /// deletes one archived part and a fresh reload shows root + part 3 —
    /// retained history is partial, never a completed job.
    func testJobReceiptRemovedMiddlePartStaysExplicitlyPartial() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gapped", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id,
                          jobPartIndex: 3)
        try writeArchive([rootPart, part2, part3], to: archive)

        // Sanity: the intact indexed job is complete before any removal.
        let writer = DropRecipeHistoryStore(fileURL: archive)
        await writer.ensureLoaded()
        let intactMembers = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: writer.batches))
        XCTAssertEqual(DropRecipeJobReceipt(members: intactMembers).status, "complete")

        // Real removal of the middle approved part, then a fresh reload.
        await writer.remove(id: part2.id)
        let reader = DropRecipeHistoryStore(fileURL: archive)
        await reader.ensureLoaded()
        XCTAssertEqual(reader.batches.count, 2)
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: reader.batches))
        XCTAssertEqual(members.map(\.id), [rootPart.id, part3.id])

        let job = DropRecipeJobReceipt(members: members, recordSource: "archive")
        XCTAssertEqual(job.status, "incomplete",
                       "root + part 3 is partial history — part 2's coverage is missing")
        XCTAssertEqual(job.missingPartIndices, [2])
        XCTAssertFalse(job.coverageProven)
        XCTAssertTrue(job.warnings.contains { $0.key == "job_parts_missing" })
        XCTAssertFalse(job.warnings.contains { $0.key == "job_tail_unproven" },
                       "part 3 deferred nothing — the retained tail is provably terminal")
        // Retained outputs stay usable and labelled — no made-up part rows.
        XCTAssertEqual(job.parts.count, 2)
        XCTAssertTrue(job.parts.flatMap(\.rows).contains { $0.source == "c.png" })
        let text = job.content(format: .text)
        XCTAssertTrue(text.contains("job_coverage_proven=false"))
        XCTAssertTrue(text.contains("job_missing_parts=2"))
        XCTAssertTrue(text.contains("warning_job_parts_missing="))
        // Retained parts keep their approved positions — part 3 is labelled
        // part_3, never renumbered into the missing part 2's slot.
        XCTAssertTrue(text.contains("part_1_begin"))
        XCTAssertTrue(text.contains("part_3_begin"))
        XCTAssertFalse(text.contains("part_2_begin"))
        XCTAssertTrue(job.content(format: .csv).contains("\"job_parts_missing\""))
        XCTAssertTrue(job.content(format: .csv).contains("\"p3.batch_id\""))
    }

    /// Removing the terminal part leaves the last retained part's deferred
    /// files honestly unresolved — later approved parts can't be ruled out —
    /// and legacy unindexed records can never prove coverage at all.
    func testJobReceiptRemovedTerminalAndLegacyCoverageStayUnknown() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Tail", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 2, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id,
                          jobPartIndex: 3)
        try writeArchive([rootPart, part2, part3], to: archive)

        // Remove the terminal part through the real path: retained part 2
        // still deferred one file, so a later approved part can't be ruled
        // out — truthful unknown, not "complete" and not a guessed remainder.
        let writer = DropRecipeHistoryStore(fileURL: archive)
        await writer.ensureLoaded()
        await writer.remove(id: part3.id)
        let reader = DropRecipeHistoryStore(fileURL: archive)
        await reader.ensureLoaded()
        let tailMembers = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: reader.batches))
        XCTAssertEqual(tailMembers.map(\.id), [rootPart.id, part2.id])
        let tailJob = DropRecipeJobReceipt(members: tailMembers, recordSource: "archive")
        XCTAssertEqual(tailJob.status, "incomplete")
        XCTAssertEqual(tailJob.missingPartIndices, [],
                       "no proven middle gap — only the tail is unproven")
        XCTAssertFalse(tailJob.coverageProven)
        XCTAssertTrue(tailJob.warnings.contains { $0.key == "job_tail_unproven" })
        XCTAssertFalse(tailJob.warnings.contains { $0.key == "job_parts_missing" })
        XCTAssertEqual(tailJob.counts.unapprovedReady, 1,
                       "the last retained part's deferred count stays factual")
        XCTAssertTrue(tailJob.content(format: .text).contains("job_missing_parts=none"))

        // Legacy unindexed records: order may be proven by distinct seconds,
        // but coverage is genuinely unknowable — never a complete claim.
        let legacyRoot = batch(recipe: recipe,
                               reports: [report("d.png", status: .succeeded(
                                   outputURL: URL(fileURLWithPath: "/tmp/d-w.jpg"), width: 8, height: 8))],
                               unapprovedReadyCount: 1, finishedAt: t0)
        let legacyPart = batch(recipe: recipe,
                               reports: [report("e.png", status: .succeeded(
                                   outputURL: URL(fileURLWithPath: "/tmp/e-w.jpg"), width: 8, height: 8))],
                               unapprovedReadyCount: 0,
                               finishedAt: t0.addingTimeInterval(60), jobID: legacyRoot.id)
        let legacyMembers = try XCTUnwrap(
            DropRecipeJobReceipt.members(for: legacyRoot, in: [legacyRoot, legacyPart]))
        let legacyJob = DropRecipeJobReceipt(members: legacyMembers, recordSource: "archive")
        XCTAssertNil(legacyJob.missingPartIndices,
                     "unindexed records can't assess coverage at all")
        XCTAssertFalse(legacyJob.coverageProven)
        XCTAssertEqual(legacyJob.status, "incomplete",
                       "genuinely unknown coverage must not claim completion")
        XCTAssertTrue(legacyJob.warnings.contains { $0.key == "job_coverage_unknown" })
        XCTAssertFalse(legacyJob.warnings.contains { $0.key == "job_order_ambiguous" },
                       "distinct-second legacy order is still proven — only coverage isn't")
        XCTAssertTrue(legacyJob.content(format: .text).contains("job_missing_parts=unknown"))
        XCTAssertEqual(legacyJob.counts.unapprovedReady, 0,
                       "order is proven so the last retained part's count is factual")
    }

    func testJobReceiptDisambiguatesDuplicateBasenamesWithoutPaths() throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("Folder A", isDirectory: true)
        let srcB = root.appendingPathComponent("Folder B", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        let recipe = DropRecipe(name: "Dup", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("photo.png", source: srcA.appendingPathComponent("photo.png"),
                                           status: .succeeded(outputURL: URL(fileURLWithPath: "/tmp/photo-w.jpg"),
                                                              width: 8, height: 8))],
                          finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("photo.png", source: srcB.appendingPathComponent("photo.png"),
                                            status: .succeeded(outputURL: URL(fileURLWithPath: "/tmp/photo-w-2.jpg"),
                                                               width: 8, height: 8))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        // Same basename twice inside one part is disambiguated the same way.
        let third = batch(recipe: recipe,
                          reports: [
                            report("photo.png", source: srcA.appendingPathComponent("photo copy.png"),
                                   status: .succeeded(outputURL: URL(fileURLWithPath: "/tmp/photo-w-3.jpg"),
                                                      width: 8, height: 8)),
                            report("photo.png", source: srcB.appendingPathComponent("photo copy.png"),
                                   status: .succeeded(outputURL: URL(fileURLWithPath: "/tmp/photo-w-4.jpg"),
                                                      width: 8, height: 8)),
                          ],
                          finishedAt: t0.addingTimeInterval(120), jobID: first.id)
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: first, in: [first, second, third]))
        let job = DropRecipeJobReceipt(members: members)
        let sources = job.parts.flatMap { $0.rows }.filter { $0.kind == .file }.map(\.source)
        XCTAssertEqual(sources, ["photo.png", "photo.png (2)", "photo.png (3)", "photo.png (4)"])
        let keys = job.parts.flatMap { $0.rows }.filter { $0.kind == .file }.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "every row keeps a unique job-scoped key")
        for content in [job.content(format: .text), job.content(format: .csv)] {
            XCTAssertFalse(content.contains(root.path))
            XCTAssertFalse(content.contains("Folder A"))
            XCTAssertFalse(content.contains("Folder B"))
            XCTAssertFalse(content.contains("file://"))
        }
    }

    func testJobReceiptRequestGuardsEveryMemberAndSaveMatchesPreview() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Guarded", maxEdge: 640, outputFormat: .jpeg,
                                quality: 0.75, suffix: "-g", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-g.jpg"), width: 10, height: 10))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("two.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/two-g.jpg"), width: 10, height: 10))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        try writeArchive([first, second], to: archive)
        let store = DropRecipeHistoryStore(fileURL: archive)
        await store.ensureLoaded()
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: first, in: store.batches))
        let request = DropRecipeReceiptRequest.job(root: members[0],
                                                   members: Array(members.dropFirst()),
                                                   revision: store.archiveRevision)
        XCTAssertTrue(request.isCurrent(in: store))
        XCTAssertEqual(request.requiredBatches, [first, second])

        // A second process loading the same archive sees the same generation.
        let store2 = DropRecipeHistoryStore(fileURL: archive)
        await store2.ensureLoaded()
        XCTAssertTrue(request.isCurrent(in: store2))

        let expectedText = DropRecipeJobReceipt(members: members, recordSource: "archive")
            .content(format: .text)
        let expectedCSV = DropRecipeJobReceipt(members: members, recordSource: "archive")
            .content(format: .csv)

        let savedText = root.appendingPathComponent("job.txt")
        let written = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil,
            jobLiveSnapshots: nil, checkedAt: nil,
            format: .text) { savedText }
        XCTAssertEqual(written, .written(savedText))
        XCTAssertEqual(try String(contentsOf: savedText, encoding: .utf8), expectedText)

        let savedCSV = root.appendingPathComponent("job.csv")
        let writtenCSV = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil,
            jobLiveSnapshots: nil, checkedAt: nil,
            format: .csv) { savedCSV }
        XCTAssertEqual(writtenCSV, .written(savedCSV))
        XCTAssertEqual(try String(contentsOf: savedCSV, encoding: .utf8), expectedCSV)

        let taken = root.appendingPathComponent("taken.txt")
        try "ORIGINAL".write(to: taken, atomically: true, encoding: .utf8)
        let collision = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil,
            jobLiveSnapshots: nil, checkedAt: nil,
            format: .text) { taken }
        XCTAssertEqual(collision, .collision)
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "ORIGINAL")

        let staleURL = root.appendingPathComponent("stale.txt")
        let stale = await DropRecipeReceiptExporter.save(
            request: request, historyStore: store, liveSnapshot: nil,
            jobLiveSnapshots: nil, checkedAt: nil,
            format: .text) {
                await store.clearAll()
                return staleURL
            }
        XCTAssertEqual(stale, .stale)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleURL.path))

        // Removing one member also invalidates the open job receipt.
        try writeArchive([first], to: archive)
        let store3 = DropRecipeHistoryStore(fileURL: archive)
        await store3.ensureLoaded()
        XCTAssertFalse(request.isCurrent(in: store3),
                       "a missing continuation member makes the job receipt stale")
    }

    func testJobReceiptOldRecordsWithoutProvenanceStaySingleReceipts() throws {
        let recipe = DropRecipe(name: "Legacy", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        // Simulates pre-provenance archives: two same-recipe batches, no jobID.
        let first = batch(recipe: recipe, reports: [report("a.png", status: .notAttempted)])
        let second = batch(recipe: recipe, reports: [report("b.png", status: .notAttempted)])
        XCTAssertNil(first.jobID)
        XCTAssertNil(second.jobID)
        XCTAssertNil(DropRecipeJobReceipt.members(for: first, in: [first, second]))
        XCTAssertNil(DropRecipeJobReceipt.members(for: second, in: [first, second]))
        // A job receipt can never anchor on a non-root continuation.
        let continuationOnly = batch(recipe: recipe, reports: [], jobID: first.id)
        XCTAssertNotNil(DropRecipeJobReceipt.members(for: continuationOnly, in: [first, continuationOnly]))
    }

    func testJobReceiptPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Job Preview", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20)),
                                   report("two.png", status: .failed(reason: "denied"))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("three.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/three-job.jpg"), width: 20, height: 20))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        try writeArchive([first, second], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: first, in: history.batches))
        let request = DropRecipeReceiptRequest.job(root: members[0],
                                                   members: Array(members.dropFirst()),
                                                   revision: history.archiveRevision)

        let (window, host) = hostOffscreen(
            DropRecipeReceiptPreviewView(historyStore: history, request: request),
            size: CGSize(width: 560, height: 680)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-receipt-preview-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-receipt-preview-pt.png"))
        }
    }

    func testJobResultsScopeResolvesOnlyProvenMembersAndInvalidates() throws {
        let recipe = DropRecipe(name: "Scoped", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             finishedAt: t0)
        let continuation = batch(recipe: recipe,
                                 reports: [report("b.png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                                 unapprovedReadyCount: 0,
                                 finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                                 jobPartIndex: 2)
        // Same-recipe batches without provenance must never join the scope.
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/u-w.jpg"), width: 8, height: 8))],
                              finishedAt: t0.addingTimeInterval(30))
        let orphan = batch(recipe: recipe, reports: [],
                           finishedAt: t0.addingTimeInterval(40), jobID: UUID())
        let archive = [rootPart, continuation, unrelated, orphan]

        // Opening from either member resolves the same canonical scope.
        let fromRoot = try XCTUnwrap(DropRecipeJobResultsScope.open(for: rootPart, in: archive))
        let fromContinuation = try XCTUnwrap(DropRecipeJobResultsScope.open(for: continuation, in: archive))
        XCTAssertEqual(fromRoot, fromContinuation)
        XCTAssertEqual(fromRoot.rootID, rootPart.id)
        XCTAssertEqual(fromRoot.members, [rootPart, continuation])
        XCTAssertEqual(fromRoot.partLabel(for: rootPart)?.index, 1)
        XCTAssertEqual(fromRoot.partLabel(for: continuation)?.index, 2)
        XCTAssertNil(fromRoot.partLabel(for: unrelated))
        XCTAssertNil(DropRecipeJobResultsScope.open(for: unrelated, in: archive))
        XCTAssertNil(DropRecipeJobResultsScope.open(for: orphan, in: archive))

        // An unrelated archive append keeps the scope valid.
        let appended = archive + [batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(90))]
        XCTAssertNotNil(fromRoot.resolve(in: appended))

        // Root vanished, membership moved, or member record rewritten all fail.
        XCTAssertNil(fromRoot.resolve(in: archive.filter { $0.id != rootPart.id }))
        XCTAssertNil(fromRoot.resolve(in: [rootPart]))
        XCTAssertNil(fromRoot.resolve(in: archive.filter { $0.id != continuation.id }))
        var rewritten = archive
        rewritten[1] = batch(recipe: recipe, reports: continuation.reports,
                             finishedAt: continuation.finishedAt, jobID: rootPart.id)
        XCTAssertNil(fromRoot.resolve(in: rewritten),
                     "a rewritten member record (new batch id) breaks the pinned scope")
        XCTAssertTrue(fromRoot.isComplete)
        XCTAssertEqual(fromRoot.counts.completed, 2)
    }

    func testJobResultsBrowseAndSearchStayInsideJob() throws {
        let recipe = DropRecipe(name: "Scoped", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("alpha.png", status: .succeeded(
                                             outputURL: URL(fileURLWithPath: "/tmp/alpha-w.jpg"), width: 8, height: 8)),
                                      report("beta.png", status: .failed(reason: "denied"))],
                             finishedAt: t0)
        let continuation = batch(recipe: recipe,
                                 reports: [report("gamma.png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/gamma-w.jpg"), width: 8, height: 8)),
                                          report("delta.png", status: .notAttempted)],
                                 finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id)
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated-secret.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/us-w.jpg"), width: 8, height: 8))],
                              finishedAt: t0.addingTimeInterval(30))
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(
            for: continuation, in: [rootPart, continuation, unrelated]))
        let snapshot = DropRecipeRecentSearchSnapshot(batches: scope.members)

        // Browse shows every retained member row, grouped root-first.
        let browse = snapshot.browse()
        XCTAssertEqual(browse.groups.map(\.batch.id), [rootPart.id, continuation.id])
        XCTAssertEqual(browse.totalMatchCount, 4)
        XCTAssertEqual(browse.shownMatchCount, 4)

        // Search stays inside the job: the unrelated batch's name cannot match.
        XCTAssertEqual(snapshot.search(query: "unrelated-secret").totalMatchCount, 0)
        XCTAssertEqual(snapshot.search(query: "gamma").groups.map(\.batch.id), [continuation.id])
        XCTAssertEqual(snapshot.search(query: "alpha", filter: .completed).totalMatchCount, 1)
        XCTAssertEqual(snapshot.search(query: "beta", filter: .completed).totalMatchCount, 0,
                       "the outcome filter still applies inside the scope")

        // Whole-archive search still finds the unrelated batch — scope is opt-in.
        let all = DropRecipeRecentSearchSnapshot(batches: [rootPart, continuation, unrelated])
        XCTAssertEqual(all.search(query: "unrelated-secret").totalMatchCount, 1)
    }

    func testJobResultsPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Job Results", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20)),
                                   report("two.png", status: .failed(reason: "denied"))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("three.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/three-job.jpg"), width: 20, height: 20))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated-secret.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/u-job.jpg"), width: 20, height: 20))],
                              finishedAt: t0.addingTimeInterval(30))
        try writeArchive([first, second, unrelated], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 720)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "job results preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-results-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-results-pt.png"))
        }
    }

    /// A job scope over history with a proven-missing middle part: retained
    /// parts keep approved labels, the gap is an explicit Missing row, and the
    /// header never claims a total it can't prove — offscreen EN + pt-PT.
    func testJobResultsGappedScopeRendersMissingPartOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gapped Job", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-gap", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-gap.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("two.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/two-gap.jpg"), width: 20, height: 20))],
                           unapprovedReadyCount: 0,
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id,
                           jobPartIndex: 2)
        let third = batch(recipe: recipe,
                          reports: [report("three.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/three-gap.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: first.id,
                          jobPartIndex: 3)
        try writeArchive([first, second, third], to: archive)
        // Real removal of the middle approved part, then reload — the scope
        // must show the gap explicitly instead of renumbering part 3.
        let writer = DropRecipeHistoryStore(fileURL: archive)
        await writer.ensureLoaded()
        await writer.remove(id: second.id)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))
        XCTAssertEqual(scope.missingPartIndices, [2])
        XCTAssertFalse(scope.isComplete)
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 720)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "gapped scope preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-scope-gapped-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-scope-gapped-pt.png"))
        }
    }

    /// The scoped saved-remainder handoff renders the exact durable draft only
    /// when its persisted jobID proves membership in the viewed job — offscreen,
    /// in English and Portuguese, with the explicit review affordance visible.
    func testJobRemainderPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Job Results", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("two.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/two-job.jpg"), width: 20, height: 20))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        try writeArchive([first, second], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))

        // Seed the durable remainder through the real storage path: one saved
        // file proven to belong to this job by persisted root id.
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        let draftStorage = DropRecipeHistoryStorage(fileURL: archive)
        _ = try await draftStorage.saveDraft(recipe: draftRecipe,
                                             destinationIdentity: FileIdentity.current(for: destDir),
                                             inputs: DropRecipeInput.stage([remainderFile]),
                                             limit: 1, jobID: first.id, replacing: nil)

        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.jobRemainderHandoff(rootID: scope.rootID).records.count, 1)

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 900)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "remainder preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-remainder-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-remainder-pt.png"))
        }
    }

    /// The lone-root gap: part 1 archived with zero continuations, durable
    /// draft proven by persisted jobID — the Recent card itself offers
    /// "Review saved remainder". Offscreen, English and Portuguese.
    func testLoneRootRemainderButtonRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Lone Root", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        // Exactly the gap state: one root batch, no continuation records.
        let lone = batch(recipe: recipe,
                         reports: [report("one.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20))],
                         unapprovedReadyCount: 1)
        try writeArchive([lone], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        XCTAssertNil(DropRecipeJobReceipt.members(for: lone, in: history.batches),
                     "fixture must reproduce the lone-root gap")

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        let draftStorage = DropRecipeHistoryStorage(fileURL: archive)
        _ = try await draftStorage.saveDraft(recipe: draftRecipe,
                                             destinationIdentity: FileIdentity.current(for: destDir),
                                             inputs: DropRecipeInput.stage([remainderFile]),
                                             limit: 1, jobID: lone.id, replacing: nil)

        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        XCTAssertNotNil(session.recentRemainderHandoff(for: lone, in: history.batches))

        let (window, host) = hostOffscreen(
            DropRecipesQuickView(store: session.store, session: session,
                                 historyStore: history, initialTab: .recent,
                                 onOpenSettings: {}),
            size: CGSize(width: 560, height: 640)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "lone-root preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("lone-root-remainder-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("lone-root-remainder-pt.png"))
        }
    }

    // MARK: - History removal gate (linked multipart confirmation)

    /// The removal classifier: proven job members gate the confirmation,
    /// everything else stays an ordinary single-batch delete.
    func testHistoryRemovalImpactClassifiesLinkedAndStandalone() throws {
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let root = batch(recipe: recipe,
                         reports: [report("a.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                         finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(60), jobID: root.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(120), jobID: root.id,
                          jobPartIndex: 3)
        let lone = batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(10))
        let unrelated = batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(20))
        let dangling = batch(recipe: recipe, reports: [],
                             finishedAt: t0.addingTimeInterval(30), jobID: UUID())
        let archive = [root, part2, part3, lone, unrelated, dangling]

        let rootImpact = DropRecipeJobReceipt.removalImpact(for: root, in: archive)
        XCTAssertEqual(rootImpact.members?.count, 3)
        XCTAssertTrue(rootImpact.isRoot)
        XCTAssertNil(rootImpact.partIndex)

        let midImpact = DropRecipeJobReceipt.removalImpact(for: part2, in: archive)
        XCTAssertEqual(midImpact.members?.count, 3)
        XCTAssertFalse(midImpact.isRoot)
        XCTAssertEqual(midImpact.partIndex, 2)

        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: lone, in: archive).members)
        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: unrelated, in: archive).members)
        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: dangling, in: archive).members,
                     "a dangling link reaches no provable job")
    }

    /// Middle-part removal through the real Recent action path: request →
    /// pending → cancel → request → confirm removes ONLY that archive entry;
    /// the surviving job reports the proven gap honestly after relaunch and
    /// the saved draft plus unrelated records stay untouched.
    func testHistoryRemovalMiddlePartConfirmLeavesTruthfulGap() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id,
                          jobPartIndex: 3)
        let unrelated = batch(recipe: recipe, reports: [],
                              finishedAt: t0.addingTimeInterval(10))
        try writeArchive([rootPart, part2, part3, unrelated], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        // Seed a durable remainder proven to this job — removal must never
        // touch it.
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        // Standalone entries still delete immediately — no confirmation.
        let removedUnrelated = await session.requestHistoryRemoval(for: unrelated)
        XCTAssertTrue(removedUnrelated)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 3)

        // The linked middle part waits for explicit confirmation.
        let requestedPart2 = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedPart2)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertEqual(pending.batchID, part2.id)
        XCTAssertEqual(pending.impact.partIndex, 2)
        XCTAssertEqual(pending.impact.members?.count, 3)
        XCTAssertFalse(pending.remainderShortcut)
        XCTAssertEqual(history.batches.count, 3, "request alone must not remove anything")

        // Cancel leaves every record untouched.
        session.cancelHistoryRemoval()
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 3)

        // Confirm removes only the middle entry's archive row.
        let requestedAgain = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedAgain)
        let confirmed = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmed)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(Set(history.batches.map(\.id)), [rootPart.id, part3.id])

        // The saved remainder survives untouched.
        guard case .saved(let savedDraft) = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive history removal")
        }
        XCTAssertEqual(savedDraft.jobID, rootPart.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))

        // Relaunch: the surviving job reports the proven gap — never complete.
        let reader = DropRecipeHistoryStore(fileURL: archive)
        await reader.ensureLoaded()
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: reader.batches))
        XCTAssertEqual(members.map(\.id), [rootPart.id, part3.id])
        let job = DropRecipeJobReceipt(members: members)
        XCTAssertEqual(job.status, "incomplete")
        XCTAssertEqual(job.missingPartIndices, [2])
        XCTAssertFalse(job.coverageProven)
    }

    /// Removing a proven job root leaves the continuation records in Recent
    /// as honest singles — the combined job view is gone, the saved draft
    /// and every file stay, and the surviving card can still reach the
    /// proven remainder through persisted jobID.
    func testHistoryRemovalRootOrphansJobButKeepsDraftAndFiles() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        let requestedRoot = await session.requestHistoryRemoval(for: rootPart)
        XCTAssertFalse(requestedRoot)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertTrue(pending.impact.isRoot)
        XCTAssertEqual(pending.impact.members?.count, 2)
        XCTAssertEqual(DropRecipeSession.historyRemovalMessage(for: pending),
                       """
                       This entry anchors a multi-part job. Removing only it leaves 1 other part(s) in Recent as individual entries — the combined job view and job receipt will no longer include them. Source files, exported outputs, and saved remainders are not deleted.
                       """)

        let confirmedRoot = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmedRoot)
        XCTAssertEqual(history.batches.map(\.id), [part2.id])

        // The continuation stays as an honest single — no job claim.
        XCTAssertNil(DropRecipeJobReceipt.members(for: part2, in: history.batches))
        // Its persisted jobID still reaches the proven saved remainder.
        XCTAssertNotNil(session.recentRemainderHandoff(for: part2, in: history.batches))
        guard case .saved = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive root removal")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))
    }

    /// A confirmation captured against one archive generation refuses once
    /// the archive moved — nothing is removed, including unrelated entries.
    func testHistoryRemovalStaleConfirmationRefusesWithoutTouching() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()

        let requestedStale = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedStale)
        XCTAssertNotNil(session.pendingHistoryRemoval)

        // The archive moves before the user confirms — the captured
        // generation no longer matches, so the delete must refuse.
        await session.deleteHistoryBatch(id: rootPart.id)
        XCTAssertEqual(history.batches.map(\.id), [part2.id])

        let confirmedStale = await session.confirmHistoryRemoval()
        XCTAssertFalse(confirmedStale)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.map(\.id), [part2.id],
                       "stale confirmation must not remove anything")
        XCTAssertNotNil(session.actionNotice)
    }

    /// A lone root with a proven saved remainder confirms through the same
    /// gate — the draft survives — while a lone root without one deletes
    /// immediately like any single batch.
    func testHistoryRemovalLoneRootRemainderAndStandalone() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let lone = batch(recipe: recipe,
                         reports: [report("a.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                         unapprovedReadyCount: 1)
        let plain = batch(recipe: recipe, reports: [],
                          finishedAt: Date(timeIntervalSince1970: 1_700_000_100))
        try writeArchive([lone, plain], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: lone.id, replacing: nil)
        await session.ensureDraftLoaded()

        // The plain single deletes immediately — the foreign-job draft
        // must not gate it.
        let removedPlain = await session.requestHistoryRemoval(for: plain)
        XCTAssertTrue(removedPlain)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.map(\.id), [lone.id])

        // The lone root with a proven remainder waits for confirmation.
        let requestedLone = await session.requestHistoryRemoval(for: lone)
        XCTAssertFalse(requestedLone)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertTrue(pending.remainderShortcut)
        XCTAssertNil(pending.impact.members)
        XCTAssertTrue(DropRecipeSession.historyRemovalMessage(for: pending).contains("saved remainder"))
        XCTAssertTrue(DropRecipeSession.historyRemovalMessage(for: pending).contains("not deleted"))

        let confirmedLone = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmedLone)
        XCTAssertTrue(history.batches.isEmpty)
        guard case .saved = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive lone-root removal")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))
    }

    /// Confirmation copy stays plain in English and Portuguese: what is
    /// forgotten, what remains, and that files and saved remainders stay.
    func testHistoryRemovalMessagesEnglishAndPortuguese() throws {
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let root = batch(recipe: recipe, reports: [],
                         finishedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let part2 = batch(recipe: recipe, reports: [],
                          finishedAt: Date(timeIntervalSince1970: 1_700_000_060),
                          jobID: root.id, jobPartIndex: 2)
        let members = [root, part2]

        let rootPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: root.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: root, in: members),
            remainderShortcut: false)
        let partPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: part2.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: part2, in: members),
            remainderShortcut: false)
        let remainderPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: root.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: root, in: [root]),
            remainderShortcut: true)

        let rootEN = DropRecipeSession.historyRemovalMessage(for: rootPending)
        XCTAssertTrue(rootEN.contains("anchors a multi-part job"))
        XCTAssertTrue(rootEN.contains("1 other part(s)"))
        XCTAssertTrue(rootEN.contains("not deleted"))
        let partEN = DropRecipeSession.historyRemovalMessage(for: partPending)
        XCTAssertTrue(partEN.contains("approved part 2"))
        XCTAssertTrue(partEN.contains("show the gap"))
        let remainderEN = DropRecipeSession.historyRemovalMessage(for: remainderPending)
        XCTAssertTrue(remainderEN.contains("saved remainder"))
        XCTAssertTrue(remainderEN.contains("Recent shortcut"))

        L10n.applyOverride("pt-PT")
        let rootPT = DropRecipeSession.historyRemovalMessage(for: rootPending)
        XCTAssertTrue(rootPT.contains("trabalho multi-parte"))
        XCTAssertTrue(rootPT.contains("não são eliminados"))
        let partPT = DropRecipeSession.historyRemovalMessage(for: partPending)
        XCTAssertTrue(partPT.contains("parte aprovada 2"))
        let remainderPT = DropRecipeSession.historyRemovalMessage(for: remainderPending)
        XCTAssertTrue(remainderPT.contains("restante guardado"))
        XCTAssertTrue(remainderPT.contains("atalho"))
        L10n.applyOverride(nil)
    }

    /// The gate driven through the real Recent window: hosting the actual
    /// controller root view, the same request the trash button issues sets
    /// `pendingHistoryRemoval` (the alert's isPresented source), cancel
    /// clears it without touching the archive, and confirm removes only the
    /// captured entry. Modal alert chrome does not render inside an
    /// offscreen host, so captures show the underlying Recent list; the
    /// pending state and archive effects are asserted directly.
    func testHistoryRemovalGateThroughRecentWindowOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let uiStore = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(
            store: uiStore, historyStore: history, revealOutputs: { _ in })

        // Seed the durable remainder up front — hosting loads draft state
        // once, so it must exist before the view appears. Proven by
        // persisted jobID it never changes the linked-member gate above.
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        let controller = DropRecipesWindowController(
            store: uiStore, session: session, historyStore: history, onOpenSettings: {})
        let (window, host) = hostOffscreen(
            controller.makeRootView(initialTab: .recent), size: CGSize(width: 560, height: 720))
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "recent view must stay offscreen")

        // Same call the trash button issues — a proven job member waits.
        let requested = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requested)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertEqual(pending.batchID, part2.id)
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("history-removal-gate-en.png"))
        }

        // Cancel through the alert's binding path — nothing is removed.
        session.cancelHistoryRemoval()
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 2)

        // Confirm removes only the captured archive entry.
        let requestedAgain = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedAgain)
        let confirmed = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmed)
        XCTAssertEqual(history.batches.map(\.id), [rootPart.id])

        // Portuguese pass: the surviving lone root now anchors a proven
        // saved remainder, so the same request waits for confirmation.
        L10n.applyOverride("pt-PT")
        let requestedLone = await session.requestHistoryRemoval(for: rootPart)
        XCTAssertFalse(requestedLone)
        XCTAssertEqual(session.pendingHistoryRemoval?.remainderShortcut, true)
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("history-removal-gate-pt.png"))
        }
        session.cancelHistoryRemoval()
        L10n.applyOverride(nil)
    }

    private func report(_ sourceName: String,
                        source: URL? = nil,
                        status: DropRecipeItemReport.Status,
                        sourceIdentity: String? = nil,
                        outputIdentity: String? = nil) -> DropRecipeItemReport {
        DropRecipeItemReport(
            id: UUID(),
            sourceURL: source ?? URL(fileURLWithPath: "/tmp/\(sourceName)", isDirectory: false),
            sourceName: sourceName,
            sourceIdentity: sourceIdentity,
            outputIdentity: outputIdentity,
            status: status
        )
    }

    private func batch(id: UUID = UUID(),
                       recipe: DropRecipe,
                       reports: [DropRecipeItemReport],
                       inputCount: Int? = nil,
                       omitInputCount: Bool = false,
                       summarizedSkips: [DropRecipeSkipReason: Int]? = nil,
                       unapprovedReadyCount: Int? = nil,
                       completion: DropRecipeBatchRecord.CompletionState = .completed,
                       finishedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
                       jobID: UUID? = nil,
                       jobPartIndex: Int? = nil) -> DropRecipeBatchRecord {
        DropRecipeBatchRecord(
            id: id,
            finishedAt: finishedAt,
            recipe: recipe,
            reports: reports,
            wasCancelled: completion == .cancelled,
            completionState: completion,
            destinationIdentity: FileIdentity.current(for: recipe.destinationURL ?? URL(fileURLWithPath: "/tmp")),
            inputCount: omitInputCount ? nil : (inputCount ?? reports.count),
            summarizedSkips: summarizedSkips,
            unapprovedReadyCount: unapprovedReadyCount,
            jobID: jobID,
            jobPartIndex: jobPartIndex
        )
    }

    private func writeArchive(_ batches: [DropRecipeBatchRecord], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: batches)).write(to: url)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropRecipeReceipt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = findTextView(in: subview) { return found }
        }
        return nil
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }

    private func sha256(_ url: URL) throws -> String {
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func writeImage(to url: URL, width: Int, height: Int,
                            type: UTType = .png, color: NSColor) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let cg = try XCTUnwrap(rep.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}

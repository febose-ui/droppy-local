import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
extension DropRecipeReceiptTests {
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
}

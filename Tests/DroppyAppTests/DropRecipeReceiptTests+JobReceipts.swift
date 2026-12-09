import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
extension DropRecipeReceiptTests {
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
}

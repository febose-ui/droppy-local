import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeSearchSmoke(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        func writeSearchReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("search-smoke.json"), options: .atomic)) != nil else { return 90 }
            return 0
        }

        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        let loadedOnMenuOpen = historyStore.isLoaded

        // Mount the real narrow runner surface already focused in Find in Recent.
        let host = NSHostingView(rootView: DropRecipesQuickView(
            store: recipeStore, session: session, historyStore: historyStore,
            initialTab: .recent, initialSearchOpen: true, initialSearchQuery: "café", onOpenSettings: {}
        ))
        host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
        let win = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = host
        win.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        win.displayIfNeeded()

        await historyStore.ensureLoaded()
        final class FSBox: @unchecked Sendable {
            private let lock = NSLock(); private var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }
        let fsBox = FSBox()
        DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
        let unicodeResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café")
        let outputResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "shared-web", filter: .completed)
        let failedResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .failed)
        let unconfirmedResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .unconfirmed)
        let pendingResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .pending)
        DropRecipeFS.setAccessProbe(nil)

        var revealStatus = "absent"
        var replacedStatus = "absent"
        var verifiedRevealCount = 0
        for group in unicodeResults.groups {
            for match in group.matches {
                if match.outcome == .completed, match.report.sourceName.contains("replaced") {
                    if let status = session.revealOutput(in: group.batch, reportID: match.report.id) {
                        replacedStatus = String(describing: status)
                    }
                } else if match.outcome == .completed, revealStatus == "absent" {
                    if let status = session.revealOutput(in: group.batch, reportID: match.report.id) {
                        revealStatus = String(describing: status)
                        if case .verified = status { verifiedRevealCount = 1 }
                    }
                }
            }
        }

        await session.ensureDraftLoaded()
        var retryOutcome = "absent"
        var remainderOutcome = "absent"
        if let group = unicodeResults.groups.first(where: { $0.batch.failedCount > 0 }),
           let match = group.matches.first(where: { $0.outcome == .failed }) {
            retryOutcome = String(describing: session.prepareRetryFailed(for: group.batch, reportID: match.report.id))
        }
        if let group = unicodeResults.groups.first(where: { $0.batch.notAttemptedCount > 0 }),
           let match = group.matches.first(where: { $0.outcome == .pending }) {
            remainderOutcome = String(describing: session.prepareRunRemaining(for: group.batch, reportID: match.report.id))
        }
        let transferState: String
        switch session.transferInspection {
        case .some(.reviewable): transferState = "reviewable"
        case .some(.owned): transferState = "owned"
        case .some(.unreadable): transferState = "unreadable"
        case .some(.unverifiable): transferState = "unverifiable"
        default: transferState = "absent"
        }
        let transferPath = historyStore.storage.transferURL.path
        await session.clearAllHistory()
        let postClearMatches = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café").totalMatchCount

        win.contentView = NSView()
        win.close()
        return writeSearchReport([
            "menuFSChecks": menuFSChecks,
            "historyLoadedOnMenuOpen": loadedOnMenuOpen,
            "filterFSChecks": fsBox.value(),
            "unicodeMatches": unicodeResults.totalMatchCount,
            "unicodeGroups": unicodeResults.groups.count,
            "outputMatches": outputResults.totalMatchCount,
            "failedMatches": failedResults.totalMatchCount,
            "unconfirmedMatches": unconfirmedResults.totalMatchCount,
            "pendingMatches": pendingResults.totalMatchCount,
            "legacyOmissions": unicodeResults.hasLegacyOmissionsInMatches,
            "revealStatus": revealStatus,
            "verifiedRevealCount": verifiedRevealCount,
            "replacedStatus": replacedStatus,
            "revealedBatches": revealed(),
            "retryOutcome": retryOutcome,
            "remainderOutcome": remainderOutcome,
            "startedJobs": session.startedJobCount,
            "transferState": transferState,
            "postClearMatches": postClearMatches,
            "transferSurvivedClear": FileManager.default.fileExists(atPath: transferPath),
            "runnerHosted": true
        ])
    }

    @MainActor
    static func executeReceipt(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        let dest = root.appendingPathComponent("Export", isDirectory: true)

        func writeReceiptReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            let shortPhase = phase.hasPrefix("receipt-") ? String(phase.dropFirst("receipt-".count)) : phase
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("receipt-\(shortPhase).json"), options: .atomic)) != nil else { return 91 }
            return 0
        }
        func sha256Hex(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        func touch(_ url: URL, _ text: String = "fixture") throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        }
        func receiptItem(_ name: String, source: URL, status: DropRecipeItemReport.Status,
                         sourceIdentity: String? = nil, outputIdentity: String? = nil) -> DropRecipeItemReport {
            DropRecipeItemReport(id: UUID(), sourceURL: source, sourceName: name,
                                 sourceIdentity: sourceIdentity, outputIdentity: outputIdentity, status: status)
        }
        final class ReceiptFSBox: @unchecked Sendable {
            private let lock = NSLock(); private var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }

        if phase == "receipt-seed" {
            await historyStore.ensureLoaded()
            let srcDir = root.appendingPathComponent("ReceiptSource", isDirectory: true)
            let saveDir = root.appendingPathComponent("ReceiptSave", isDirectory: true)
            try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)

            let failSrc = srcDir.appendingPathComponent("fail.png")
            let pendingSrc = srcDir.appendingPathComponent("pending.png")
            func src(_ name: String) -> URL { srcDir.appendingPathComponent(name) }

            let keepOut = dest.appendingPathComponent("keep-web.jpg")
            let goneOut = dest.appendingPathComponent("gone-web.jpg")
            let swapOut = dest.appendingPathComponent("swap-renamed.jpg")
            var keepID: String?; var goneID: String?; var swapID: String?
            do {
                try touch(failSrc)
                try touch(pendingSrc)
                try touch(keepOut, "keep-v1")
                try touch(goneOut, "gone-v1")
                try touch(swapOut, "swap-v1")
                keepID = FileIdentity.current(for: keepOut)
                goneID = FileIdentity.current(for: goneOut)
                swapID = FileIdentity.current(for: swapOut)
                try FileManager.default.removeItem(at: goneOut)
                try touch(swapOut, "swap-v2-replaced")
            } catch {
                return writeReceiptReport(["outcome": "seedFailed", "error": "fixture: \(error)"])
            }

            let recipe = DropRecipe(name: "Receipt Fixture", maxEdge: 800, outputFormat: .jpeg,
                                    quality: 0.8, suffix: "-web", destinationPath: dest.path)
            let finishedAt = Date(timeIntervalSince1970: 1_800_000_000)
            let finalReports = [
                receiptItem("keep.png", source: src("keep.png"),
                            status: .succeeded(outputURL: keepOut, width: 16, height: 16),
                            outputIdentity: keepID),
                receiptItem("gone.png", source: src("gone.png"),
                            status: .succeeded(outputURL: goneOut, width: 16, height: 16),
                            outputIdentity: goneID),
                receiptItem("swap.png", source: src("swap.png"),
                            status: .succeeded(outputURL: swapOut, width: 16, height: 16),
                            outputIdentity: swapID),
                receiptItem("fail.png", source: failSrc,
                            status: .failed(reason: "fixture encode failure"),
                            sourceIdentity: FileIdentity.current(for: failSrc)),
                receiptItem("skip.txt", source: src("skip.txt"),
                            status: .skipped(reason: DropRecipeSkipReason.folder.message)),
                receiptItem("cancel.png", source: src("cancel.png"), status: .cancelled),
                receiptItem("pending.png", source: pendingSrc, status: .notAttempted,
                            sourceIdentity: FileIdentity.current(for: pendingSrc)),
                receiptItem("mystery.png", source: src("mystery.png"), status: .unconfirmed),
            ]
            let batch = DropRecipeBatchRecord(
                id: UUID(), finishedAt: finishedAt, recipe: recipe, reports: finalReports,
                wasCancelled: false, completionState: .interrupted,
                destinationIdentity: FileIdentity.current(for: dest),
                inputCount: finalReports.count, unapprovedReadyCount: 1
            )
            let initialReports = finalReports.map { report -> DropRecipeItemReport in
                guard report.status.isSkipped == false else { return report }
                return DropRecipeItemReport(id: report.id, sourceURL: report.sourceURL,
                                            sourceName: report.sourceName,
                                            sourceIdentity: report.sourceIdentity,
                                            outputIdentity: nil, status: .notAttempted)
            }
            let initial = DropRecipeBatchRecord(
                id: batch.id, finishedAt: finishedAt, recipe: recipe, reports: initialReports,
                wasCancelled: false, completionState: .inProgress,
                destinationIdentity: batch.destinationIdentity,
                inputCount: batch.inputCount, unapprovedReadyCount: batch.unapprovedReadyCount
            )
            do {
                try await historyStore.storage.begin(initial)
                for report in finalReports {
                    switch report.status {
                    case .succeeded(let url, let w, let h):
                        try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                            status: .succeeded(outputURL: url, width: w, height: h),
                            outputIdentity: report.outputIdentity)
                    case .failed(let reason):
                        try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                            status: .failed(reason: reason))
                    case .cancelled:
                        try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                            status: .cancelled)
                    case .unconfirmed:
                        try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                            status: .unconfirmed)
                    case .skipped, .notAttempted, .inProgress:
                        break
                    }
                }
                let outcome = await historyStore.storage.finish(batch)
                historyStore.apply(outcome.snapshot)
            } catch {
                return writeReceiptReport(["outcome": "seedFailed", "error": "\(error)"])
            }
            guard let archived = historyStore.batches.first else {
                return writeReceiptReport(["outcome": "seedFailed", "error": "archive empty"])
            }
            let fsBox = ReceiptFSBox()
            DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
            let textContent = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
                .content(format: .text)
            let csvContent = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
                .content(format: .csv)
            DropRecipeFS.setAccessProbe(nil)
            let receipt = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
            return writeReceiptReport([
                "outcome": "seeded",
                "batchID": batch.id.uuidString,
                "archiveRevision": historyStore.archiveRevision,
                "batches": historyStore.batches.count,
                "renderFSChecks": fsBox.value(),
                "textBytes": textContent.utf8.count,
                "csvBytes": csvContent.utf8.count,
                "textSHA256": sha256Hex(Data(textContent.utf8)),
                "csvSHA256": sha256Hex(Data(csvContent.utf8)),
                "counts": [
                    "completed": receipt.counts.completed, "failed": receipt.counts.failed,
                    "skipped": receipt.counts.skipped, "cancelled": receipt.counts.cancelled,
                    "notRun": receipt.counts.notRun, "unconfirmed": receipt.counts.unconfirmed,
                    "recordedReports": receipt.counts.recordedReports,
                    "unapprovedReady": receipt.counts.unapprovedReady ?? -1,
                    "unrecordedReports": receipt.counts.unrecordedReports,
                ],
                "rows": receipt.rows.count,
                "renamedRows": receipt.rows.filter(\.renamed).count,
                "notCheckedRows": receipt.rows.filter { $0.verification == .notChecked }.count,
                "warnings": receipt.warnings.map(\.key),
            ])
        }

        // receipt-verify: distinct process after the seed exited. Reloads the
        // real archive (the Recent path), rebuilds the identical receipt,
        // checks identities only on the explicit action, and exercises the
        // guarded save boundary with injected fixture destinations.
        await historyStore.ensureLoaded()
        guard let batch = historyStore.batches.first else {
            return writeReceiptReport(["outcome": "verifyFailed", "error": "archive empty"])
        }
        let seedURL = root.appendingPathComponent("receipt-seed.json")
        let seedReport = (try? JSONSerialization.jsonObject(with: Data(contentsOf: seedURL))) as? [String: Any] ?? [:]
        let request = DropRecipeReceiptRequest.archive(batch, revision: historyStore.archiveRevision)
        let currentBefore = request.isCurrent(in: historyStore)

        let renderBox = ReceiptFSBox()
        DropRecipeFS.setAccessProbe { _ in renderBox.inc() }
        let uncheckedReceipt = DropRecipeBatchReceipt(batch: batch, recordSource: request.recordSource)
        let textContent = uncheckedReceipt.content(format: .text)
        let csvContent = uncheckedReceipt.content(format: .csv)
        DropRecipeFS.setAccessProbe(nil)
        let renderFSChecks = renderBox.value()
        let textHash = sha256Hex(Data(textContent.utf8))
        let csvHash = sha256Hex(Data(csvContent.utf8))

        let inspectBox = ReceiptFSBox()
        DropRecipeFS.setAccessProbe { _ in inspectBox.inc() }
        let snapshot = DropRecipeHistoryVerification.inspectBatch(batch)
        DropRecipeFS.setAccessProbe(nil)
        let inspectFSChecks = inspectBox.value()
        let checkedAt = Date(timeIntervalSince1970: 1_800_000_100)
        let checkedReceipt = DropRecipeBatchReceipt(
            batch: batch, liveSnapshot: snapshot, checkedAt: checkedAt,
            recordSource: request.recordSource)
        func verification(ofOutput name: String) -> String? {
            checkedReceipt.rows.first { $0.output == name }?.verification.rawValue
        }
        func verification(ofSource name: String) -> String? {
            checkedReceipt.rows.first { $0.source == name }?.verification.rawValue
        }

        let saveDir = root.appendingPathComponent("ReceiptSave", isDirectory: true)
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        let watchedFiles = batch.reports.compactMap { report -> URL? in
            switch report.status {
            case .succeeded(let url, _, _): return url
            case .failed, .notAttempted: return report.sourceURL
            default: return nil
            }
        }.filter { FileManager.default.fileExists(atPath: $0.path) }
        let beforeHashes = watchedFiles.reduce(into: [String: String]()) { $0[$1.path] = sha256Hex((try? Data(contentsOf: $1)) ?? Data()) }

        var saveOutcomes: [String: String] = [:]
        var collisionPreserved = false
        var staleFileAbsent = false
        var filesAfterSave: [String] = []
        var textBytesMatch = false
        var csvBytesMatch = false
        do {
            let cancelOutcome = await DropRecipeReceiptExporter.save(
                request: request, historyStore: historyStore,
                liveSnapshot: nil, checkedAt: nil, format: .text) { nil }
            saveOutcomes["cancel"] = String(describing: cancelOutcome)

            let textURL = saveDir.appendingPathComponent("saved-text.txt")
            let textOutcome = await DropRecipeReceiptExporter.save(
                request: request, historyStore: historyStore,
                liveSnapshot: nil, checkedAt: nil, format: .text) { textURL }
            saveOutcomes["text"] = String(describing: textOutcome)
            let textBytes = (try? String(contentsOf: textURL, encoding: .utf8)) ?? ""
            textBytesMatch = textBytes == textContent

            let csvURL = saveDir.appendingPathComponent("saved-csv.csv")
            let csvOutcome = await DropRecipeReceiptExporter.save(
                request: request, historyStore: historyStore,
                liveSnapshot: nil, checkedAt: nil, format: .csv) { csvURL }
            saveOutcomes["csv"] = String(describing: csvOutcome)
            csvBytesMatch = ((try? String(contentsOf: csvURL, encoding: .utf8)) ?? "") == csvContent

            let takenURL = saveDir.appendingPathComponent("taken.txt")
            try touch(takenURL, "ORIGINAL")
            let collisionOutcome = await DropRecipeReceiptExporter.save(
                request: request, historyStore: historyStore,
                liveSnapshot: nil, checkedAt: nil, format: .text) { takenURL }
            saveOutcomes["collision"] = String(describing: collisionOutcome)
            collisionPreserved = (try? String(contentsOf: takenURL, encoding: .utf8)) == "ORIGINAL"

            let staleURL = saveDir.appendingPathComponent("stale.txt")
            let staleOutcome = await DropRecipeReceiptExporter.save(
                request: request, historyStore: historyStore,
                liveSnapshot: nil, checkedAt: nil, format: .text) {
                    await historyStore.clearAll()
                    return staleURL
                }
            saveOutcomes["stale"] = String(describing: staleOutcome)
            staleFileAbsent = !FileManager.default.fileExists(atPath: staleURL.path)
            filesAfterSave = (try? FileManager.default.contentsOfDirectory(atPath: saveDir.path).sorted()) ?? []
        } catch {
            saveOutcomes["error"] = "\(error)"
        }

        let probePasteboard = NSPasteboard(name: NSPasteboard.Name("receipt-probe-\(ProcessInfo.processInfo.processIdentifier)"))
        let copyOK = DropRecipeReceiptIO.copy(textContent, pasteboard: probePasteboard)
        let pasteboardMatch = probePasteboard.string(forType: .string) == textContent
        let afterHashes = watchedFiles.reduce(into: [String: String]()) { $0[$1.path] = sha256Hex((try? Data(contentsOf: $1)) ?? Data()) }
        let sourcesUnchanged = beforeHashes == afterHashes

        return writeReceiptReport([
            "outcome": "verified",
            "batchID": batch.id.uuidString,
            "isCurrent": currentBefore,
            "renderFSChecks": renderFSChecks,
            "inspectFSChecks": inspectFSChecks,
            "textSHA256": textHash, "csvSHA256": csvHash,
            "seedTextSHA256": seedReport["textSHA256"] as? String ?? "",
            "seedCSVSHA256": seedReport["csvSHA256"] as? String ?? "",
            "textHashMatch": textHash == (seedReport["textSHA256"] as? String ?? ""),
            "csvHashMatch": csvHash == (seedReport["csvSHA256"] as? String ?? ""),
            "verification": [
                "keep-web.jpg": verification(ofOutput: "keep-web.jpg") ?? "absent",
                "gone-web.jpg": verification(ofOutput: "gone-web.jpg") ?? "absent",
                "swap-renamed.jpg": verification(ofOutput: "swap-renamed.jpg") ?? "absent",
                "fail.png": verification(ofSource: "fail.png") ?? "absent",
                "pending.png": verification(ofSource: "pending.png") ?? "absent",
            ],
            "saveOutcomes": saveOutcomes,
            "savedTextBytesMatch": textBytesMatch,
            "savedCSVBytesMatch": csvBytesMatch,
            "collisionPreserved": collisionPreserved,
            "staleFileAbsent": staleFileAbsent,
            "requestCurrentAfterClear": request.isCurrent(in: historyStore),
            "filesAfterSave": filesAfterSave,
            "copyOK": copyOK, "pasteboardMatch": pasteboardMatch,
            "sourcesUnchanged": sourcesUnchanged,
            "textMarkers": textContent.contains("status=interrupted")
                && textContent.contains("completed=3") && textContent.contains("rows_begin")
                && textContent.contains("rows_end") && textContent.contains("warning_files_not_checked="),
            "csvMarkers": csvContent.hasPrefix("record_type,key,value,source,output,outcome,detail,renamed,count,verification\n")
                && csvContent.contains("\"unapproved\"") && csvContent.contains("not_in_part"),
        ])
    }

}

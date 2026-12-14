import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeFileTrayDraft(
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
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)

        func writeFileTrayReport(_ fields: [String: Any], name: String) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("\(name).json"), options: .atomic)) != nil else { return 66 }
            return 0
        }
        func sha256Hex(_ url: URL) -> String? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        func openSavedFileTrayDraft() async -> DropRecipeSession.StagedBatch? {
            await session.ensureDraftLoaded()
            guard case .saved(let draft) = session.draftState else { return nil }
            await session.openDraft(draft)
            return session.stagedBatch
        }
        let boardName = NSPasteboard.Name("DropRecipeFileTrayProbe.\(ProcessInfo.processInfo.processIdentifier)")
        let clipboard = ClipboardService(startMonitoring: false, defaults: recipeStore.defaultsDomain,
                                         pasteboard: NSPasteboard(name: boardName),
                                         imagesDirectory: root.appendingPathComponent("ClipImages", isDirectory: true))

        if phase == "filetray-draft-save" {
            let files = ((try? FileManager.default.contentsOfDirectory(at: srcA, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard files.count == 3 else { return 62 }
            session.updateSelected { $0.destinationPath = dest.path }
            guard let recipe = session.selectedRecipe else { return 63 }
            clipboard.addFiles(files)
            let items = clipboard.items
            guard items.count == 3 else { return 64 }
            // Deliberately exercise a non-filesystem order: second, first,
            // then the unsupported text row. The draft must keep exactly this.
            let expected = [items[1], items[0], items[2]]
            let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: expected, recipe: recipe)
            guard case .staged = outcome, let preview = session.stagedBatch else { return 65 }
            let save = await session.saveStagedBatchAsDraft(reviewing: preview.id)
            guard case .saved(let draft) = save else { return 66 }
            let outputs = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            return writeFileTrayReport([
                "purpose": draft.purpose == .stagedSelection ? "stagedSelection" : "wrong",
                "limit": draft.limit ?? -1,
                "order": draft.sources.map { URL(fileURLWithPath: $0.path).lastPathComponent },
                "ids": draft.sources.map(\.id.uuidString),
                "identitiesStable": draft.sources.allSatisfy { FileIdentity.isStable($0.identity) },
                "recipeMatches": draft.recipe == recipe,
                "destinationMatches": draft.recipe?.destinationURL?.standardizedFileURL.path == dest.standardizedFileURL.path,
                "stagedClosed": session.stagedBatch == nil,
                "startedJobs": session.startedJobCount,
                "outputsBeforeApproval": outputs
            ], name: phase)
        }

        if phase == "filetray-draft-resume" {
            guard let prior = try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("filetray-draft-save.json"))) as? [String: Any],
                  let preview = await openSavedFileTrayDraft(),
                  case .saved(let draft) = session.draftState else { return 67 }
            let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            let orderedNames = preview.inputs.map(\.url.lastPathComponent)
            let exact = orderedNames == prior["order"] as? [String]
                && preview.inputs.map(\.id.uuidString) == prior["ids"] as? [String]
                && preview.inputs.map(\.capturedIdentity) == draft.sources.map { Optional($0.identity) }
            let startedBefore = session.startedJobCount
            guard exact, startedBefore == 0, let run = session.startRun(reviewing: preview.id) else { return 68 }
            await run.value
            let summary = session.phase.finishedSummary
            let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            return writeFileTrayReport([
                "exactOrderIdentity": true,
                "originIsSavedDraft": preview.origin.draft == draft,
                "recipeMatchesDraft": preview.approvedRecipe == draft.recipe,
                "outputsBeforeApproval": outputsBefore,
                "startedBeforeApproval": startedBefore,
                "completed": summary?.succeededCount ?? -1,
                "skipped": summary?.skippedCount ?? -1,
                "cancelled": summary?.cancelledCount ?? -1,
                "unconfirmed": summary?.unconfirmedCount ?? -1,
                "notAttempted": summary?.notAttemptedCount ?? -1,
                "resultKind": summary.map { String(describing: DropRecipeResultKind(summary: $0)) } ?? "missing",
                "draftConsumed": session.draftState == .absent,
                "outputsAfterApproval": outputsAfter
            ], name: phase)
        }

        if phase == "filetray-draft-kill-after-publish" {
            guard let preview = await openSavedFileTrayDraft(),
                  let run = session.startRun(reviewing: preview.id, afterPublishBeforeReceipt: { _, _ in
                      Darwin._exit(0)
                  }) else { return 69 }
            await run.value
            return 70
        }

        if phase == "filetray-draft-inspect" {
            await session.ensureDraftLoaded()
            await historyStore.ensureLoaded()
            guard let interrupted = historyStore.batches.first(where: { $0.completionState == .interrupted }) else { return 71 }
            let firstOutput = dest.appendingPathComponent(DropRecipePlanner.outputStem(for: interrupted.reports[0].sourceURL, suffix: interrupted.recipe.suffix) + "." + interrupted.recipe.outputFormat.fileExtension)
            let firstHashBefore = sha256Hex(firstOutput)
            let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            let preparation = session.prepareRunRemaining(for: interrupted)
            guard case .staged = preparation, let preview = session.stagedBatch else { return 72 }
            let linked = preview.jobID == interrupted.id && preview.jobPartIndex == 2
            let stagedNames = preview.inputs.map(\.url.lastPathComponent)
            let startedBefore = session.startedJobCount
            guard linked, startedBefore == 0, let run = session.startRun(reviewing: preview.id) else { return 73 }
            await run.value
            let summary = session.phase.finishedSummary
            let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            let reloaded = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
            await reloaded.ensureLoaded()
            let rootRecord = reloaded.batches.first(where: { $0.id == interrupted.id })
            let members = rootRecord.flatMap { DropRecipeJobReceipt.members(for: $0, in: reloaded.batches) }
            return writeFileTrayReport([
                "interruptedID": interrupted.id.uuidString,
                "unconfirmedNames": interrupted.reports.filter { $0.status == .unconfirmed }.map(\.sourceName),
                "notAttemptedNames": interrupted.reports.filter { $0.status == .notAttempted }.map(\.sourceName),
                "outputsBeforeResume": outputsBefore,
                "firstOutputHashBefore": firstHashBefore as Any,
                "resumeJobLinked": linked,
                "resumePartIndex": preview.jobPartIndex ?? -1,
                "staged": stagedNames,
                "startedBeforeApproval": startedBefore,
                "completed": summary?.succeededCount ?? -1,
                "summaryJobIDMatches": summary?.jobID == interrupted.id,
                "summaryPartIndex": summary?.jobPartIndex ?? -1,
                "memberCount": members?.count ?? -1,
                "memberStates": members?.map(\.completionState.rawValue).joined(separator: ",") ?? "",
                "jobStatus": members.map { DropRecipeJobReceipt(members: $0, recordSource: "probe").status } ?? "missing",
                "outputsAfterResume": outputsAfter,
                "firstOutputUnchanged": sha256Hex(firstOutput) != nil && sha256Hex(firstOutput) == firstHashBefore,
                "draftConsumed": session.draftState == .absent
            ], name: phase)
        }
        return 61
    }

}

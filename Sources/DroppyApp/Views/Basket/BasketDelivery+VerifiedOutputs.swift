import Foundation

/// The Basket topology a destination picker offered. Slot contents may change
/// freely; this records only the user-visible shape that determines whether a
/// numbered Basket exists at all. A later mismatch means the user must make
/// BasketDelivery — verified-output delivery: destination resolution,
/// duplicate detection and addition reports. Split from the core add/deliver job;
/// same enum, so the trailing brace is the extension's own.
extension BasketDelivery {
    @discardableResult
    /// The context shown by the destination picker. This method is only called
    /// after the user opens the selection summary; ordinary menu opens and
    /// search typing never probe slot state through it.
    static func destinationContext(
        defaults: UserDefaults = .droppy,
        stores explicitStores: [ShelfTrayStore]? = nil
    ) -> BasketVerifiedOutputDestinationContext {
        let topology = BasketSlotTopology.current(defaults: defaults)
        let automatic = topology.availableSlots.isEmpty ? -1 : automaticSlot(defaults: defaults, stores: explicitStores)
        return BasketVerifiedOutputDestinationContext(topology: topology, automaticSlot: automatic)
    }

    private static func automaticSlot(
        defaults: UserDefaults,
        stores explicitStores: [ShelfTrayStore]?
    ) -> Int {
        if let explicitStores, !explicitStores.isEmpty {
            let filled = Set(explicitStores.indices.filter { !explicitStores[$0].items.isEmpty })
            return min(BasketSlots.choose(visible: [], filled: filled, multi: multi(in: defaults)), explicitStores.count - 1)
        }
        if let controller = BasketController.active, controller.deliveryDomain === defaults {
            return controller.preferredDeliverySlot()
        }
        return deliverySlot(in: defaults)
    }

    /// Adds intentionally selected, durable Drop Recipe outputs to the existing
    /// Basket without presenting it. The first pass is only a precheck; after
    /// any queueing delay the archive rows, output identities, destination
    /// topology, cross-slot Basket state and insertion are evaluated again in
    /// one main-actor publication boundary. An invalidated explicit destination
    /// blocks publication rather than silently falling back to another slot.
    @discardableResult
    static func addVerifiedOutputs(
        selections: [DropRecipeRecentOutputSelection],
        historyStore: DropRecipeHistoryStore,
        destination: BasketVerifiedOutputDestination = .automatic,
        defaults: UserDefaults = .droppy,
        stores explicitStores: [ShelfTrayStore]? = nil,
        precheckDelayNanoseconds: UInt64 = 0,
        beforePublication: (@MainActor () -> Void)? = nil
    ) async -> BasketVerifiedOutputAdditionReport {
        var seenSelections = Set<DropRecipeRecentOutputSelection>()
        var uniqueBuilding: [DropRecipeRecentOutputSelection] = []
        for selection in selections where seenSelections.insert(selection).inserted {
            uniqueBuilding.append(selection)
        }
        let unique = uniqueBuilding
        var alreadyPresent = selections.count - unique.count
        let explicitDestinationSlot: Int?
        if case .slot(let requested, _) = destination {
            explicitDestinationSlot = requested
        } else {
            explicitDestinationSlot = nil
        }
        guard !unique.isEmpty else {
            return BasketVerifiedOutputAdditionReport(
                requestedCount: selections.count, addedCount: 0, alreadyPresentCount: alreadyPresent,
                missingCount: 0, changedCount: 0, archiveRevision: historyStore.archiveRevision,
                precheckVerifiedCount: 0, writeInProgress: historyStore.isEditing,
                slot: -1, addedPaths: [], duplicateLocations: [],
                destinationRequiresReselection: false, explicitDestinationSlot: explicitDestinationSlot
            )
        }

        // Off-main precheck: useful work and, just as importantly, the suspension
        // point a queued operation may cross. Nothing from this pass is trusted.
        let precheckStatuses = await StructuredOffMain.immediate(priority: .userInitiated) { () -> [DropRecipeHistoryVerification.FileStatus] in
            if precheckDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: precheckDelayNanoseconds)
            }
            return unique.map { selection in
                guard case .succeeded(let url, _, _) = selection.report.status else { return .unverifiable }
                return DropRecipeHistoryVerification.verifyFile(url: url, expectedIdentity: selection.report.outputIdentity)
            }
        }
        let precheckVerified = precheckStatuses.filter(\.isVerified).count

        // Content evidence captured in the same off-main pass: at most 128 KiB
        // per file, only for rows the user reviewed with a signet. The
        // publication boundary compares bytes of evidence, never file bytes.
        let currentSignets: [UUID: DropRecipeOutputSignet] = await StructuredOffMain.immediate(priority: .userInitiated) { () -> [UUID: DropRecipeOutputSignet] in
            var result: [UUID: DropRecipeOutputSignet] = [:]
            for selection in unique where selection.signet != nil {
                guard case .succeeded(let url, _, _) = selection.report.status else { continue }
                result[selection.reportID] = DropRecipeOutputSignet.capture(for: url)
            }
            return result
        }

        beforePublication?()

        let revision = historyStore.archiveRevision
        let writeInProgress = historyStore.isEditing
        var missing = 0
        var changed = 0
        struct Candidate {
            let reportID: UUID
            let url: URL
            let expectedIdentity: String
            /// The evidence just verified equal to what the user reviewed;
            /// it parks with the row so post-parking edits stay detectable.
            /// Nil for intentionally legacy selections, which park as they
            /// always did — identity-tracked, content-unverified.
            let signet: DropRecipeOutputSignet?
        }
        var candidates: [Candidate] = []

        if writeInProgress {
            changed = unique.count
        } else {
            for selection in unique {
                guard let resolved = DropRecipeRecentOutputSelection.resolve(selection, in: historyStore.batches),
                      case .succeeded(let outputURL, _, _) = resolved.report.status else {
                    changed += 1
                    continue
                }
                // A malformed or legacy row must never turn the original input
                // into a Basket file merely because it claims success.
                guard outputURL.standardizedFileURL != resolved.report.sourceURL.standardizedFileURL else {
                    changed += 1
                    continue
                }
                switch DropRecipeHistoryVerification.verifyFile(url: outputURL, expectedIdentity: resolved.report.outputIdentity) {
                case .verified(let verifiedURL):
                    if let identity = resolved.report.outputIdentity {
                        // The identity is the same filesystem object, but an
                        // ordinary in-place edit would still pass that check.
                        // A reviewed selection carries the evidence captured
                        // when the user saw the row; any drift means the copy
                        // decision must be made again instead of authenticating
                        // content nobody reviewed.
                        if let reviewed = selection.signet {
                            if currentSignets[selection.reportID] != reviewed {
                                changed += 1
                            } else {
                                candidates.append(Candidate(reportID: resolved.report.id, url: verifiedURL, expectedIdentity: identity, signet: reviewed))
                            }
                        } else if selection.evidenceRequired {
                            // Reviewed on the real surface but never signed:
                            // the capture failed or never landed. Copying on
                            // stable identity alone would authenticate content
                            // nobody reviewed, so the row needs a fresh review.
                            changed += 1
                        } else {
                            candidates.append(Candidate(reportID: resolved.report.id, url: verifiedURL, expectedIdentity: identity, signet: nil))
                        }
                    } else {
                        changed += 1
                    }
                case .missing:
                    missing += 1
                case .replaced, .unverifiable:
                    changed += 1
                }
            }
        }

        // Duplicate offers inside one operation count as already present after
        // the first verified offer. Both path and stable file identity are
        // considered; same basenames with different identities remain distinct.
        var freshCandidates: [Candidate] = []
        var seenPaths = Set<String>()
        var seenIdentities = Set<String>()
        for candidate in candidates {
            let path = candidate.url.standardizedFileURL.path
            let duplicatePath = !seenPaths.insert(path).inserted
            let duplicateIdentity = !seenIdentities.insert(candidate.expectedIdentity).inserted
            if duplicatePath || duplicateIdentity {
                alreadyPresent += 1
            } else {
                freshCandidates.append(candidate)
            }
        }

        let parkedItems: [(slot: Int, item: ShelfTrayStore.Item)]
        if let explicitStores {
            parkedItems = explicitStores.enumerated().flatMap { slot, store in
                store.items.map { (slot: slot, item: $0) }
            }
        } else if let controller = BasketController.active, controller.deliveryDomain === defaults {
            parkedItems = controller.deliveryStores().enumerated().flatMap { slot, store in
                store.items.map { (slot: slot, item: $0) }
            }
        } else {
            parkedItems = (0..<BasketSlots.maximum).flatMap { slot in
                persistedItems(slot: slot, in: defaults).map { (slot: slot, item: $0) }
            }
        }

        var fresh: [Candidate] = []
        var duplicateLocations: [BasketVerifiedOutputDuplicateLocation] = []
        for candidate in freshCandidates {
            let parked = parkedMatch(for: candidate.url, expectedIdentity: candidate.expectedIdentity, items: parkedItems)
            switch parked.match {
            case .none:
                fresh.append(candidate)
            case .alreadyPresent:
                alreadyPresent += 1
                if let slot = parked.slot {
                    duplicateLocations.append(BasketVerifiedOutputDuplicateLocation(reportID: candidate.reportID, slot: slot))
                }
            case .conflict:
                changed += 1
            }
        }

        let currentTopology = BasketSlotTopology.current(defaults: defaults)
        var targetSlot = -1
        var requiresReselection = false
        switch destination {
        case .automatic:
            if currentTopology.availableSlots.isEmpty {
                requiresReselection = true
            } else {
                targetSlot = automaticSlot(defaults: defaults, stores: explicitStores)
            }
        case .slot(let requested, let offeredTopology):
            if offeredTopology != currentTopology || !currentTopology.availableSlots.contains(requested) {
                requiresReselection = true
            } else {
                targetSlot = requested
            }
        }
        if targetSlot >= 0 {
            let slotExists = targetSlot < currentTopology.maximum
                && (explicitStores == nil || targetSlot < (explicitStores?.count ?? 0))
            if !slotExists || !currentTopology.availableSlots.contains(targetSlot) {
                targetSlot = -1
                requiresReselection = true
            }
        }

        // A destination failure never redirects files. Verified rows that
        // would otherwise have been inserted count as changed for this add;
        // rows already present remain truthfully already present wherever
        // global dedupe found them, and are never moved into the requested slot.
        if requiresReselection {
            changed += fresh.count
            fresh = []
        }

        var inserted: [ShelfTrayStore.Item] = []
        if !fresh.isEmpty, targetSlot >= 0 {
            let urls = fresh.map(\.url)
            // The evidence the approval just verified parks with each row, so
            // a post-parking edit is distinguishable from the reviewed content
            // on later explicit use. Legacy rows simply carry none.
            let signets = Dictionary(uniqueKeysWithValues: fresh.compactMap { token in
                token.signet.map { (token.url.path, $0) }
            })
            if let explicitStores, !explicitStores.isEmpty {
                inserted = explicitStores[targetSlot].addIdentityTrackedDirectFiles(urls, signets: signets)
            } else if let controller = BasketController.active, controller.deliveryDomain === defaults {
                inserted = controller.store(forSlot: targetSlot).addIdentityTrackedDirectFiles(urls, signets: signets)
            } else {
                inserted = ShelfTrayStore(
                    defaults: defaults,
                    key: BasketSlots.storeKey(forSlot: targetSlot),
                    copiesFolderName: BasketSlots.copiesFolderName(forSlot: targetSlot)
                ).addIdentityTrackedDirectFiles(urls, signets: signets)
            }
            if inserted.count < fresh.count {
                alreadyPresent += fresh.count - inserted.count
            }
        }

        return BasketVerifiedOutputAdditionReport(
            requestedCount: selections.count,
            addedCount: inserted.count,
            alreadyPresentCount: alreadyPresent,
            missingCount: missing,
            changedCount: changed,
            archiveRevision: revision,
            precheckVerifiedCount: precheckVerified,
            writeInProgress: writeInProgress,
            slot: targetSlot,
            addedPaths: inserted.map(\.path),
            duplicateLocations: duplicateLocations,
            destinationRequiresReselection: requiresReselection,
            explicitDestinationSlot: explicitDestinationSlot
        )
    }

    private struct ParkedMatchResult {
        let match: ParkedMatch
        let slot: Int?
    }

    private static func parkedMatch(
        for url: URL,
        expectedIdentity: String,
        items: [(slot: Int, item: ShelfTrayStore.Item)]
    ) -> ParkedMatchResult {
        let path = url.standardizedFileURL.path
        var alreadyPresentSlot: Int?
        var sawConflict = false

        for entry in items where !entry.item.copyFailed {
            let item = entry.item
            let itemPath = URL(fileURLWithPath: item.path).standardizedFileURL.path
            let sourcePath = item.source.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            let samePath = pathsEqual(itemPath, path) || (sourcePath.map { pathsEqual($0, path) } ?? false)
            var recordedIdentityMatches = false
            var hasRecordedIdentity = false
            if let recorded = item.fileID {
                hasRecordedIdentity = true
                recordedIdentityMatches = recorded == expectedIdentity || FileIdentity.matches(recorded, url) == true
            }

            if item.isDirectReference {
                if samePath {
                    if !hasRecordedIdentity || recordedIdentityMatches {
                        alreadyPresentSlot = alreadyPresentSlot ?? entry.slot
                    } else {
                        sawConflict = true
                    }
                } else if recordedIdentityMatches {
                    alreadyPresentSlot = alreadyPresentSlot ?? entry.slot
                }
            } else if samePath {
                // A protected copy is already a Basket representation of this
                // original output path under the store's `source ?? path` rule.
                alreadyPresentSlot = alreadyPresentSlot ?? entry.slot
            }
        }
        if let alreadyPresentSlot { return ParkedMatchResult(match: .alreadyPresent, slot: alreadyPresentSlot) }
        return ParkedMatchResult(match: sawConflict ? .conflict : .none, slot: nil)
    }

    private static func pathsEqual(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        return URL(fileURLWithPath: lhs).resolvingSymlinksInPath().standardizedFileURL.path
            == URL(fileURLWithPath: rhs).resolvingSymlinksInPath().standardizedFileURL.path
    }

}

import Foundation

/// The Basket topology a destination picker offered. Slot contents may change
/// freely; this records only the user-visible shape that determines whether a
/// numbered Basket exists at all. A later mismatch means the user must make
/// the destination choice again instead of silently retargeting their files.
struct BasketSlotTopology: Equatable, Sendable {
    let basketEnabled: Bool
    let multi: Bool
    let maximum: Int

    var availableSlots: [Int] {
        guard basketEnabled else { return [] }
        return multi ? Array(0..<maximum) : [0]
    }

    static func current(defaults: UserDefaults) -> BasketSlotTopology {
        BasketSlotTopology(
            basketEnabled: defaults.object(forKey: SettingsKey.basketEnabled) as? Bool ?? true,
            multi: defaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true,
            maximum: BasketSlots.maximum
        )
    }
}

/// The destination represented by the picker. Automatic deliberately carries
/// no slot or topology: it means "use the shake policy when the add actually
/// publishes". An explicit slot carries the exact offered topology so even an
/// off/on settings flip cannot be mistaken for the same user choice.
enum BasketVerifiedOutputDestination: Equatable, Sendable {
    case automatic
    case slot(Int, topology: BasketSlotTopology)
}

/// A display snapshot for the picker. `automaticSlot` is explanatory only;
/// automatic publication recomputes it at the real Basket boundary.
struct BasketVerifiedOutputDestinationContext: Equatable, Sendable {
    let topology: BasketSlotTopology
    let automaticSlot: Int
}

/// Where one duplicate already lives. Paths are deliberately absent: the UI
/// can name the output and Basket without disclosing unrelated file locations.
struct BasketVerifiedOutputDuplicateLocation: Equatable, Sendable, Identifiable {
    let reportID: UUID
    let slot: Int

    var id: String { "\(reportID.uuidString):\(slot)" }
}

/// Exact accounting for one explicit Find in Recent → Basket publication.
/// `changed` intentionally includes stale archive rows, substituted outputs,
/// unverifiable rows, ineligible outcomes, and Basket rows blocked by a
/// different file identity; those are all cases where the file the user saw
/// is no longer the file that may be parked.
struct BasketVerifiedOutputAdditionReport: Equatable, Sendable {
    let requestedCount: Int
    let addedCount: Int
    let alreadyPresentCount: Int
    let missingCount: Int
    let changedCount: Int
    let archiveRevision: Int
    let precheckVerifiedCount: Int
    let writeInProgress: Bool
    let slot: Int
    let addedPaths: [String]
    let duplicateLocations: [BasketVerifiedOutputDuplicateLocation]
    let destinationRequiresReselection: Bool
    let explicitDestinationSlot: Int?

    init(requestedCount: Int, addedCount: Int, alreadyPresentCount: Int, missingCount: Int,
         changedCount: Int, archiveRevision: Int, precheckVerifiedCount: Int, writeInProgress: Bool,
         slot: Int, addedPaths: [String],
         duplicateLocations: [BasketVerifiedOutputDuplicateLocation] = [],
         destinationRequiresReselection: Bool = false,
         explicitDestinationSlot: Int? = nil) {
        self.requestedCount = requestedCount
        self.addedCount = addedCount
        self.alreadyPresentCount = alreadyPresentCount
        self.missingCount = missingCount
        self.changedCount = changedCount
        self.archiveRevision = archiveRevision
        self.precheckVerifiedCount = precheckVerifiedCount
        self.writeInProgress = writeInProgress
        self.slot = slot
        self.addedPaths = addedPaths
        self.duplicateLocations = duplicateLocations
        self.destinationRequiresReselection = destinationRequiresReselection
        self.explicitDestinationSlot = explicitDestinationSlot
    }

    var accountedCount: Int { addedCount + alreadyPresentCount + missingCount + changedCount }
}

/// Files that arrive from outside the app — the `droppy-local://add/tray`
/// URL, Finder's Services menu, opt-in tracked folders and the MCP `tray.*`
/// tools — park in a Basket slot, the app's only visible file surface.
/// Before pass 4 they were written to `shelf.tray.v1`, whose page was
/// removed in the Pass 1 declutter, so the accepted files vanished.
@MainActor
enum BasketDelivery {
    /// The slot a delivery landed in (-1 when nothing was taken) and how many
    /// unique input URLs were accepted for parking. `added` is an input-count
    /// contract: it is not the number of successful asynchronous Protect
    /// originals copies, nor the number of files a directory later expands into.
    typealias Result = (slot: Int, added: Int)

    /// Delivers `files` through `stores` — the running controller's own, so
    /// an open basket updates in place and each slot key keeps one writer.
    /// The slot picked is the one a shake would pick; files already parked
    /// in any slot are skipped on the same identity the stores dedupe on.
    @discardableResult
    static func deliver(_ files: [URL], into stores: [ShelfTrayStore],
                        visible: Set<Int>, filled: Set<Int>,
                        defaults: UserDefaults = .droppy) -> Result {
        guard !stores.isEmpty else { return (-1, 0) }
        let slot = min(BasketSlots.choose(visible: visible, filled: filled,
                                          multi: multi(in: defaults)), stores.count - 1)
        let fresh = uniqueAccepted(files, parkedPaths: parkedPaths(in: stores))
        guard !fresh.isEmpty else { return (slot, 0) }
        stores[slot].add(fresh)
        return (slot, fresh.count)
    }

    /// The outside-app entry point. Writes go through `BasketController`'s
    /// stores when it is running on the same domain; without one — before
    /// launch finishes — a fresh store lands them on the persisted choice
    /// for that domain.
    @discardableResult
    static func add(_ files: [URL], defaults: UserDefaults = .droppy) -> Result {
        if let controller = BasketController.active,
           controller.deliveryDomain === defaults {
            return controller.deliver(files)
        }
        let fresh = uniqueAccepted(files, parkedPaths: parkedPaths(in: defaults))
        guard !fresh.isEmpty else { return (-1, 0) }
        let slot = deliverySlot(in: defaults)
        ShelfTrayStore(defaults: defaults,
                       key: BasketSlots.storeKey(forSlot: slot),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: slot)).add(fresh)
        return (slot, fresh.count)
    }

    /// Files already parked, across every slot, for `tray.list`: persisted
    /// order is per-slot newest first, so the union is re-sorted by `added`.
    static func items(in defaults: UserDefaults) -> [ShelfTrayStore.Item] {
        var items: [ShelfTrayStore.Item] = []
        for slot in 0..<BasketSlots.maximum {
            items.append(contentsOf: persistedItems(slot: slot, in: defaults))
        }
        return items.sorted { $0.added > $1.added }
    }

    /// The slot a delivery lands in with no controller running: the smallest
    /// already-parked slot, so files stay together; slot 0 otherwise.
    static func deliverySlot(in defaults: UserDefaults) -> Int {
        let filled = Set((0..<BasketSlots.maximum).filter { !persistedItems(slot: $0, in: defaults).isEmpty })
        return BasketSlots.choose(visible: [], filled: filled, multi: multi(in: defaults))
    }

    /// Every original path parked in any slot — `source ?? path`, the same
    /// identity the stores dedupe on. Failed-copy placeholders don't block a
    /// retry, matching `knownSources`.
    static func parkedPaths(in stores: [ShelfTrayStore]) -> Set<String> {
        Set(stores.flatMap { $0.items.filter { !$0.copyFailed }.map { $0.source ?? $0.path } })
    }

    static func parkedPaths(in defaults: UserDefaults) -> Set<String> {
        (0..<BasketSlots.maximum).reduce(into: Set<String>()) {
            $0.formUnion(persistedItems(slot: $1, in: defaults)
                .filter { !$0.copyFailed }
                .map { $0.source ?? $0.path })
        }
    }

    /// Accepts the first occurrence of each input path that is not already
    /// parked, in passed order. The parked set is seeded once, then every path
    /// is inserted as it is considered, so a repeated URL later in the same
    /// batch is not counted or handed to the store again. Identity stays the
    /// exact `$0.path` the stores dedupe on — no standardization or resolution.
    private static func uniqueAccepted(_ files: [URL], parkedPaths: Set<String>) -> [URL] {
        var known = parkedPaths
        return files.filter { known.insert($0.path).inserted }
    }

    static func persistedItems(slot: Int, in defaults: UserDefaults) -> [ShelfTrayStore.Item] {
        guard let data = defaults.data(forKey: BasketSlots.storeKey(forSlot: slot)),
              let items = try? JSONDecoder().decode([ShelfTrayStore.Item].self, from: data) else { return [] }
        return items
    }

    private static func multi(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true
    }

    private enum ParkedMatch {
        case none
        case alreadyPresent
        case conflict
    }

    /// Adds intentionally selected, durable Drop Recipe outputs to the existing
    /// Basket without presenting it. The first pass is only a precheck; after
    /// any queueing delay the archive rows, output identities, cross-slot Basket
    /// state and insertion are evaluated again in one main-actor publication
    /// boundary. That boundary is what makes concurrent clicks from two surfaces
    /// dedupe instead of racing.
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
        var unique: [DropRecipeRecentOutputSelection] = []
        for selection in selections where seenSelections.insert(selection).inserted {
            unique.append(selection)
        }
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
        let precheckStatuses = await Task.detached(priority: .userInitiated) { () -> [DropRecipeHistoryVerification.FileStatus] in
            if precheckDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: precheckDelayNanoseconds)
            }
            return unique.map { selection in
                guard case .succeeded(let url, _, _) = selection.report.status else { return .unverifiable }
                return DropRecipeHistoryVerification.verifyFile(url: url, expectedIdentity: selection.report.outputIdentity)
            }
        }.value
        let precheckVerified = precheckStatuses.filter(\.isVerified).count

        // Content evidence captured in the same off-main pass: at most 128 KiB
        // per file, only for rows the user reviewed with a signet. The
        // publication boundary compares bytes of evidence, never file bytes.
        let currentSignets: [UUID: DropRecipeOutputSignet] = await Task.detached(priority: .userInitiated) { () -> [UUID: DropRecipeOutputSignet] in
            var result: [UUID: DropRecipeOutputSignet] = [:]
            for selection in unique where selection.signet != nil {
                guard case .succeeded(let url, _, _) = selection.report.status else { continue }
                result[selection.reportID] = DropRecipeOutputSignet.capture(for: url)
            }
            return result
        }.value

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

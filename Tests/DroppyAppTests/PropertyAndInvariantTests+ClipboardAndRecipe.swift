import AppKit
import os
import SwiftUI
import XCTest
@testable import DroppyApp

/// PropertyAndInvariantTests — clipboard ordering/pruning oracle properties
/// and drop-recipe filename allocation invariants. Split by behavior cluster.
extension PropertyAndInvariantTests {
    func testClipboardOrderedPruneAndSizeCapMatchNaiveOracle() throws {
        var rng = SeededRNG(seed: 505)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        for trial in 0..<60 {
            let count = rng.int(in: 0...80)
            let items: [ClipboardItem] = (0..<count).map { idx in
                ClipboardItem(
                    type: .all,
                    text: String(repeating: "x", count: rng.int(in: 10...200)) + "-\(idx)",
                    date: now.addingTimeInterval(TimeInterval(-rng.int(in: 0...10) * 86400)),
                    isStarred: rng.bool(),
                    isPinned: rng.bool()
                )
            }

            // A: ordered equivalence against reference stable sort
            for pinnedFirst in [true, false] {
                func oracleRank(_ item: ClipboardItem) -> Int {
                    if item.isPinned, item.isStarred { return 0 }
                    if item.isPinned { return pinnedFirst ? 1 : 2 }
                    if item.isStarred { return pinnedFirst ? 2 : 1 }
                    return 3
                }
                let expectedIDs = items.enumerated()
                    .sorted { (oracleRank($0.element), $0.offset) < (oracleRank($1.element), $1.offset) }
                    .map(\.element.id)
                let actualIDs = ClipboardService.ordered(items, pinnedFirst: pinnedFirst).map(\.id)
                XCTAssertEqual(actualIDs, expectedIDs, "ordered mismatch at trial \(trial)")
            }

            // B: pruneExpired keeps pinned items and matches age oracle
            let defaults = TestDefaults.make().defaults
            defaults.set(rng.pick(["1 day", "1 week", "1 month", "Forever"]), forKey: SettingsKey.keepEntriesFor)
            defaults.set(true, forKey: SettingsKey.noEntryLimit)
            let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
            for item in items.reversed() { service.addItem(item) }
            let before = service.items
            service.pruneExpired(now: now)
            let maxAge: TimeInterval? = switch defaults.string(forKey: SettingsKey.keepEntriesFor) {
            case "1 day": 86400
            case "1 week": 7 * 86400
            case "1 month": 30 * 86400
            default: nil
            }
            if let maxAge {
                let expected = before.filter { $0.isPinned || now.timeIntervalSince($0.date) < maxAge }.map(\.id)
                XCTAssertEqual(service.items.map(\.id), expected)
                XCTAssertTrue(before.filter(\.isPinned).allSatisfy { p in service.items.contains { $0.id == p.id } })
            } else {
                XCTAssertEqual(service.items.map(\.id), before.map(\.id))
            }
        }
    }

    func testClipboardSizeCapAndPruneLinearTimeAt2500Items() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        defaults.set("1 day", forKey: SettingsKey.keepEntriesFor)
        defaults.set(1, forKey: ClipboardService.sizeCapKey) // 1 MB cap

        // Seed 2,500 items x ~1 KB (> 2.5 MB total), half expired, 10 pinned.
        let seeded: [ClipboardItem] = (0..<2500).map { i in
            ClipboardItem(
                type: .all,
                text: String(repeating: "a", count: 1024) + "-\(i)",
                date: now.addingTimeInterval(i.isMultiple(of: 2) ? -200_000 : -60),
                isStarred: i.isMultiple(of: 7),
                isPinned: i < 10
            )
        }
        defaults.set(try JSONEncoder().encode(seeded), forKey: "droppy.clipboard.v1")
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())

        var ordered: [ClipboardItem] = []
        let elapsed = PerfBudget.measureThreadCPUMs {
            ordered = ClipboardService.ordered(service.items, pinnedFirst: true)
            service.pruneExpired(now: now)
            // Trigger enforceSizeCap via addItem on >1 MB surviving unpinned clips.
            service.addItem(ClipboardItem(type: .all, text: String(repeating: "b", count: 1024) + "-trigger", date: now))
        } / 1_000

        XCTAssertEqual(ordered.count, 2500)
        XCTAssertLessThanOrEqual(service.items.map { Int64($0.text.utf8.count) }.reduce(0, +), 1_048_576)
        XCTAssertEqual(service.items.filter(\.isPinned).count, 10)
        print(String(format: "CLIPBOARD_ORDER_PRUNE_CAP_2500_CPU_MS %.2f", elapsed * 1_000))
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(30) / 1_000, "O(N) ordered + pruneExpired + enforceSizeCap on 2500 items should complete quickly")
    }

    // MARK: - 6. DropRecipePlanner Filename Allocation & Suffix Safety

    func testDropRecipeFilenameAllocationUniquenessAndSuffixSafetyProperties() throws {
        var rng = SeededRNG(seed: 606)
        let dir = try makeFolder()

        // Pre-populate a few conflicting outputs on disk
        try Data().write(to: dir.appendingPathComponent("photo-web.jpg"))
        try Data().write(to: dir.appendingPathComponent("photo-web-2.jpg"))

        for _ in 0..<40 {
            let batchCount = rng.int(in: 5...60)
            let srcDir = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

            var inputs: [DropRecipeInput] = []
            for idx in 0..<batchCount {
                let stem = rng.pick(["Photo", "photo", "Scan", "scan", "IMG"])
                let ext = rng.pick(["png", "jpg"])
                let sub = srcDir.appendingPathComponent("sub\(idx)", isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                let file = sub.appendingPathComponent("\(stem).\(ext)")
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
                inputs.append(DropRecipeInput(url: file, capturedIdentity: FileIdentity.current(for: file)))
            }

            let recipe = DropRecipe(name: "Prop", maxEdge: 1280, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dir.path)
            let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
            var seenLower: Set<String> = []
            for item in plan.items {
                if case .ready(let filename, let destURL, _) = item.outcome {
                    let lower = filename.lowercased()
                    XCTAssertFalse(seenLower.contains(lower), "duplicate output filename: \(filename)")
                    seenLower.insert(lower)
                    XCTAssertFalse(DropRecipeFS.entryExists(path: destURL.path), "allocated existing file on disk: \(destURL.path)")
                    XCTAssertEqual(destURL.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
                }
            }
        }

        // Unsafe suffix fuzzing
        for bad in ["../escape", "a/b", "a\\b", "a:b", "..", "\n", String(repeating: "a", count: 65)] {
            XCTAssertFalse(DropRecipe.isSafeSuffix(bad), "unsafe suffix passed: \(bad.debugDescription)")
        }
    }

    func testDropRecipePlannerDuplicateStemsScaleLinearlyWithoutQuadraticLstatStorm() throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        var inputs: [DropRecipeInput] = []
        let n = 600
        for idx in 0..<n {
            let sub = root.appendingPathComponent("f\(idx)", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let url = sub.appendingPathComponent("same.png")
            try Data("img\(idx)".utf8).write(to: url)
            inputs.append(DropRecipeInput(url: url, capturedIdentity: FileIdentity.current(for: url)))
        }

        let probeCounter = OSAllocatedUnfairLock(initialState: 0)
        DropRecipeFS.setAccessProbe { _ in
            probeCounter.withLock { $0 += 1 }
        }

        let recipe = DropRecipe(name: "Scale", maxEdge: 1280, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dest.path)
        var plan: DropRecipePlan!
        let elapsed = PerfBudget.measureThreadCPUMs {
            plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        } / 1_000
        DropRecipeFS.setAccessProbe(nil)

        let probes = probeCounter.withLock { $0 }
        XCTAssertEqual(plan.readyCount, n)
        // Legacy O(N^2) did n*(n+1)/2 = 180,300 allocateFilename probes; O(N) does ~n (+lstat for inputs/dest).
        XCTAssertLessThan(probes, n * 4, "must stay O(N), not quadratic lstat probes")
        print(String(format: "DROP_RECIPE_DUP_STEMS_600_CPU_MS %.2f", elapsed * 1_000))
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(20) / 1_000, "600 duplicate-stem plan must stay sub-second")
    }

    // MARK: - 7. Exhaustive Finite-Domain Invariant Verification
}

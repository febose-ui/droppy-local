import AppKit
import os
import SwiftUI
import XCTest
@testable import DroppyApp

/// Verifies user-initiated Locate Original recovery for missing modern
/// single-file Clips across Card Grid and Classic List layouts, isolated
/// relaunch persistence, strict identity matching, duplicate/stale guards,
/// cache invalidation, and render/scroll responsiveness.
/// Disposable temporary folders, named pasteboards, off-screen windows, and
/// injected pickers only — never touches the real clipboard or takes focus.
@MainActor
final class ClipLocateOriginalTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - 1. End-to-end move/rename, impostor, cancel, wrong file, metadata & relaunch

    func testMovedAndRenamedOriginalRepairsInPlacePreservesMetadataSurvivesRelaunchAndRejectsImpostor() async throws {
        let dir = try makeFolder()
        let movedDir = dir.appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let oldURL = dir.appendingPathComponent("report.txt")
        let movedURL = movedDir.appendingPathComponent("Quarterly Report.txt")
        let unrelatedURL = dir.appendingPathComponent("other.txt")
        try Data("ORIGINAL REPORT".utf8).write(to: oldURL)
        try Data("UNRELATED FILE".utf8).write(to: unrelatedURL)

        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)

        // Place clips before and after our target so array order/timestamp and
        // non-nil source metadata are explicitly verified.
        let olderClip = ClipboardItem(type: .all, text: "older note", detail: "Copied text",
                                      date: Date(timeIntervalSinceNow: -300))
        service.addItem(olderClip)
        let captured = try await capture([oldURL], service: service, board: board)
        // Re-record with explicit non-nil sourceBundleID, pin, star, and tag.
        let seeded = ClipboardItem(
            id: captured.id,
            type: captured.type,
            text: captured.text,
            detail: captured.detail,
            date: captured.date,
            isStarred: true,
            isPinned: true,
            sourceBundleID: "com.apple.finder",
            tag: "Work",
            filePaths: captured.filePaths,
            fileIDs: captured.fileIDs
        )
        service.removeItem(captured)
        service.addItem(seeded)
        let newerClip = ClipboardItem(type: .all, text: "newer note", detail: "Copied text",
                                      date: Date(timeIntervalSinceNow: 10))
        service.addItem(newerClip)

        let targetIdx = try XCTUnwrap(service.items.firstIndex(where: { $0.id == seeded.id }))
        let original = service.items[targetIdx]
        XCTAssertTrue(original.isPinned)
        XCTAssertTrue(original.isStarred)
        XCTAssertEqual(original.tag, "Work")
        XCTAssertEqual(original.sourceBundleID, "com.apple.finder")
        let originalDate = original.date
        let originalIDs = try XCTUnwrap(original.fileIDs)
        XCTAssertTrue(service.canLocateOriginal(original))

        // Genuinely move + Finder-like rename the original, and create an impostor at the old path.
        try FileManager.default.moveItem(at: oldURL, to: movedURL)
        try Data("IMPOSTOR AT OLD PATH".utf8).write(to: oldURL)

        board.clearContents()
        board.setString("keep fixture", forType: .string)

        let availability = ClipAvailabilityStore(probe: service.fileProbe, ttl: 300,
                                                 currentItems: { [weak service] in service?.items ?? [] })
        XCTAssertTrue(availability.scheduleCheckIfNeeded(for: original))
        try await waitUntil { availability.status(for: original) == .missing }

        var pickedURL: URL?
        var announcements: [(title: String, symbol: String, tint: String)] = []
        let view = IslandClipboardView(
            clipboard: service,
            island: IslandState(),
            availability: availability,
            layoutOverride: "New clipboard",
            showSourceOverride: false,
            announceFeedback: { announcements.append(($0, $1, $2)) },
            pickOriginal: { _ in pickedURL }
        )
        let (window, hosting) = host(view)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // A. Picking the impostor at the old path fails closed (.wrongFile).
        pickedURL = oldURL
        let impostorOutcome = view.performLocateOriginal(original)
        guard case .refused(.wrongFile, let wrongFB) = impostorOutcome else {
            return XCTFail("expected .refused(.wrongFile) for impostor, got \(impostorOutcome)")
        }
        XCTAssertTrue(wrongFB.title.localizedCaseInsensitiveContains("copy"), "guides user to copy as new")
        XCTAssertEqual(service.items[targetIdx].text, oldURL.path, "clip path unchanged after impostor pick")
        XCTAssertEqual(try Data(contentsOf: oldURL), Data("IMPOSTOR AT OLD PATH".utf8), "impostor untouched")
        XCTAssertEqual(board.string(forType: .string), "keep fixture", "pasteboard untouched")

        // B. Picking a separate unrelated file also fails closed (.wrongFile).
        pickedURL = unrelatedURL
        let wrongOutcome = view.performLocateOriginal(original)
        guard case .refused(.wrongFile, _) = wrongOutcome else {
            return XCTFail("expected .refused(.wrongFile) for unrelated file, got \(wrongOutcome)")
        }
        XCTAssertEqual(service.items[targetIdx].text, oldURL.path)

        // C. Cancelling the picker is silent and leaves everything untouched.
        let countBeforeCancel = announcements.count
        pickedURL = nil
        XCTAssertEqual(view.performLocateOriginal(original), .cancelled)
        XCTAssertEqual(announcements.count, countBeforeCancel, "cancel is silent")
        XCTAssertEqual(service.items[targetIdx].text, oldURL.path)

        // D. Picking the genuine moved/renamed original repairs in place.
        pickedURL = movedURL
        let repairOutcome = view.performLocateOriginal(original)
        guard case .repaired(let repaired, let repairedFB) = repairOutcome else {
            return XCTFail("expected .repaired, got \(repairOutcome)")
        }
        XCTAssertEqual(repairedFB.title, L10n.s("Original file linked."))
        XCTAssertEqual(repaired.id, original.id, "preserves clip ID")
        XCTAssertEqual(repaired.date, originalDate, "preserves timestamp")
        XCTAssertEqual(service.items.firstIndex(where: { $0.id == original.id }), targetIdx, "preserves list order")
        XCTAssertTrue(repaired.isPinned, "preserves pin")
        XCTAssertTrue(repaired.isStarred, "preserves star")
        XCTAssertEqual(repaired.tag, "Work", "preserves tag")
        XCTAssertEqual(repaired.sourceBundleID, original.sourceBundleID, "preserves source metadata")
        XCTAssertEqual(repaired.detail, original.detail)
        XCTAssertEqual(repaired.fileIDs, originalIDs, "keeps same stable identity")
        XCTAssertEqual(repaired.text, movedURL.standardizedFileURL.path)
        XCTAssertEqual(board.string(forType: .string), "keep fixture", "repair never mutates pasteboard")

        // Passive cache invalidated on same-ID path change and settles to `.available`.
        try await waitUntil { availability.status(for: repaired) == .available }
        XCTAssertEqual(availability.status(for: repaired), .available)

        // Isolated relaunch right after repair preserves exact path, timestamp,
        // order, pin/star/tag, sourceBundleID, and stable file identity.
        let relaunched = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        XCTAssertEqual(relaunched.items.firstIndex(where: { $0.id == original.id }), targetIdx,
                       "relaunch preserves exact list order")
        let loaded = try XCTUnwrap(relaunched.items.first(where: { $0.id == original.id }))
        XCTAssertEqual(loaded.text, movedURL.standardizedFileURL.path)
        XCTAssertEqual(loaded.date, originalDate)
        XCTAssertTrue(loaded.isPinned)
        XCTAssertTrue(loaded.isStarred)
        XCTAssertEqual(loaded.tag, "Work")
        XCTAssertEqual(loaded.sourceBundleID, "com.apple.finder")
        XCTAssertEqual(loaded.fileIDs, originalIDs)
        XCTAssertFalse(relaunched.isMissing(loaded))

        // Point-of-use preview/share/copy work on the moved original via named pasteboard
        // both before and after relaunch.
        XCTAssertEqual(ClipShare.resolve(repaired, in: service), .success([movedURL.standardizedFileURL]))
        XCTAssertEqual(ClipShare.resolve(loaded, in: relaunched), .success([movedURL.standardizedFileURL]))
        board.clearContents()
        XCTAssertTrue(relaunched.copyToClipboard(loaded))
        XCTAssertEqual(fileURLs(on: board).map(\.standardizedFileURL), [movedURL.standardizedFileURL])

        // Impostor at old path is still rejected against the clip's identity.
        XCTAssertEqual(FileIdentity.matches(originalIDs[0], oldURL), false)

        // Replacing the file at the NEW path later still fails fresh point-of-use checks.
        try replace(movedURL, in: movedDir)
        XCTAssertTrue(relaunched.isMissing(loaded))
        XCTAssertEqual(ClipShare.resolve(loaded, in: relaunched), .failure(.missing))
        board.clearContents(); board.setString("keep after replace", forType: .string)
        XCTAssertFalse(relaunched.copyToClipboard(loaded))
        XCTAssertEqual(board.string(forType: .string), "keep after replace")
    }

    // MARK: - 2. Classic list layout + late old-path completion after same-ID repair

    func testClassicListHostedLocateOriginalAndCacheInvalidationIgnoresLateOldPathCheck() async throws {
        let dir = try makeFolder()
        let oldURL = dir.appendingPathComponent("slide.pdf")
        let movedURL = dir.appendingPathComponent("slide-final.pdf")
        try Data("SLIDE".utf8).write(to: oldURL)

        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()

        final class Gate: @unchecked Sendable {
            let cond = NSCondition()
            var open = false
            func wait() { cond.lock(); while !open { cond.wait() }; cond.unlock() }
            func release() { cond.lock(); open = true; cond.broadcast(); cond.unlock() }
        }
        let oldEntered = DispatchSemaphore(value: 0)
        let oldGate = Gate()
        let oldFinished = DispatchSemaphore(value: 0)
        let gateOld = OSAllocatedUnfairLock(initialState: false)

        let probe = ClipFileProbe(
            matchesIdentity: { recorded, url in
                if gateOld.withLock({ $0 }) && url.standardizedFileURL.path == oldURL.standardizedFileURL.path {
                    oldEntered.signal()
                    oldGate.wait()
                    defer { oldFinished.signal() }
                    return false
                }
                return FileIdentity.matches(recorded, url)
            },
            fileExists: { FileManager.default.fileExists(atPath: $0) }
        )

        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: probe)
        let item = try await capture([oldURL], service: service, board: board)
        try FileManager.default.moveItem(at: oldURL, to: movedURL)

        let availability = ClipAvailabilityStore(probe: probe, ttl: 300,
                                                 currentItems: { [weak service] in service?.items ?? [] })
        // Kick off a slow check for the OLD path that will complete late AFTER repair.
        gateOld.withLock { $0 = true }
        XCTAssertTrue(availability.scheduleCheckIfNeeded(for: item))
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { oldEntered.wait(); c.resume() }
        }
        // Only the already-in-flight background check stays blocked on `oldGate`;
        // live point-of-use `isMissing` inside `locateOriginal` runs normally.
        gateOld.withLock { $0 = false }

        let view = IslandClipboardView(
            clipboard: service,
            island: IslandState(),
            availability: availability,
            layoutOverride: "Classic",
            showSourceOverride: false,
            announceFeedback: { _, _, _ in },
            pickOriginal: { _ in movedURL }
        )
        let (window, hosting) = host(view)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // Repair while the old-path check is still blocked.
        guard case .repaired(let repaired, _) = view.performLocateOriginal(item) else {
            oldGate.release()
            return XCTFail("expected Classic list repair to succeed")
        }
        try await waitUntil { availability.status(for: repaired) == .available }

        // Release late old-path `.missing` completion: must NOT corrupt repaired same-ID clip.
        oldGate.release()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { oldFinished.wait(); c.resume() }
        }
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(availability.status(for: repaired), .available,
                       "late old-path check must never overwrite repaired same-ID clip")
    }

    // MARK: - 3. Unverifiable identifier/volume fails closed with guidance

    func testUnverifiableIdentifierOrVolumeFailsClosedWithCopyAsNewGuidance() async throws {
        let dir = try makeFolder()
        let oldURL = dir.appendingPathComponent("note.txt")
        let movedURL = dir.appendingPathComponent("note-moved.txt")
        try Data("NOTE".utf8).write(to: oldURL)

        let unreadableTarget = OSAllocatedUnfairLock(initialState: false)
        let probe = ClipFileProbe(
            matchesIdentity: { recorded, url in
                if unreadableTarget.withLock({ $0 }) && url.standardizedFileURL.path == movedURL.standardizedFileURL.path {
                    return nil   // simulates volume UUID or file identifier unreadable
                }
                return FileIdentity.matches(recorded, url)
            },
            fileExists: { FileManager.default.fileExists(atPath: $0) }
        )
        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: probe)
        let item = try await capture([oldURL], service: service, board: board)
        try FileManager.default.moveItem(at: oldURL, to: movedURL)

        unreadableTarget.withLock { $0 = true }
        let outcome = ClipLocateOriginal.run(item: item, in: service, pick: { _ in movedURL })
        guard case .refused(.unverifiable, let fb) = outcome else {
            return XCTFail("expected .refused(.unverifiable), got \(outcome)")
        }
        XCTAssertTrue(fb.title.localizedCaseInsensitiveContains("copy"), "guidance advises copying as a new clip")
        XCTAssertEqual(service.items.first(where: { $0.id == item.id })?.text, oldURL.path, "failed closed, clip untouched")
    }

    // MARK: - 4. Duplicate destination refuses without overwriting or merging

    func testDuplicateDestinationRefusesWithoutOverwritingOrMergingOtherClip() async throws {
        let dir = try makeFolder()
        let oldURL = dir.appendingPathComponent("a.txt")
        let movedURL = dir.appendingPathComponent("a-moved.txt")
        let companionURL = dir.appendingPathComponent("b.txt")
        try Data("A".utf8).write(to: oldURL)
        try Data("B".utf8).write(to: companionURL)

        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        let missingClip = try await capture([oldURL], service: service, board: board)

        try FileManager.default.moveItem(at: oldURL, to: movedURL)
        // Another saved single-file clip already occupies `movedURL`.
        let existingAtDest = try await capture([movedURL], service: service, board: board)
        service.setTag("Personal", on: existingAtDest)
        XCTAssertEqual(service.items.count, 2)

        let singleDup = ClipLocateOriginal.run(item: missingClip, in: service, pick: { _ in movedURL })
        guard case .refused(.duplicateDestination, _) = singleDup else {
            return XCTFail("expected .refused(.duplicateDestination), got \(singleDup)")
        }
        XCTAssertEqual(service.items.count, 2, "no merge or overwrite")
        XCTAssertEqual(service.items.first(where: { $0.id == missingClip.id })?.text, oldURL.path)
        XCTAssertEqual(service.items.first(where: { $0.id == existingAtDest.id })?.tag, "Personal")

        // Remove the single-file occupant and instead have a group clip occupying `movedURL`.
        service.removeItem(existingAtDest)
        let groupAtDest = try await capture([movedURL, companionURL], service: service, board: board)
        let groupDup = ClipLocateOriginal.run(item: missingClip, in: service, pick: { _ in movedURL })
        guard case .refused(.duplicateDestination, _) = groupDup else {
            return XCTFail("expected .refused(.duplicateDestination) against group clip, got \(groupDup)")
        }
        XCTAssertEqual(service.items.first(where: { $0.id == groupAtDest.id })?.fileURLs, [movedURL, companionURL])
        XCTAssertEqual(service.items.first(where: { $0.id == missingClip.id })?.text, oldURL.path)
    }

    // MARK: - 5. Stale / changing state while picker is open

    func testStalePickerResultsWhenClipRemovedRecreatedOrAlreadyRepaired() async throws {
        let dir = try makeFolder()

        // A. Clip removed while picker is open.
        do {
            let oldURL = dir.appendingPathComponent("rem.txt")
            let movedURL = dir.appendingPathComponent("rem-moved.txt")
            try Data("REM".utf8).write(to: oldURL)
            let board = TestDefaults.pasteboard()
            let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
            let item = try await capture([oldURL], service: service, board: board)
            try FileManager.default.moveItem(at: oldURL, to: movedURL)

            let outcome = ClipLocateOriginal.run(item: item, in: service) { _ in
                service.removeItem(item)
                return movedURL
            }
            guard case .refused(.stale, _) = outcome else {
                return XCTFail("expected .stale when removed, got \(outcome)")
            }
            XCTAssertTrue(service.items.isEmpty, "removed clip must not be resurrected")
        }

        // B. Clip recaptured with a new file at the same path while picker is open.
        do {
            let oldURL = dir.appendingPathComponent("recap.txt")
            let movedURL = dir.appendingPathComponent("recap-moved.txt")
            try Data("OLD".utf8).write(to: oldURL)
            let board = TestDefaults.pasteboard()
            let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
            let item = try await capture([oldURL], service: service, board: board)
            try FileManager.default.moveItem(at: oldURL, to: movedURL)
            try Data("FRESH".utf8).write(to: oldURL)
            let freshID = try XCTUnwrap(FileIdentity.current(for: oldURL))

            let outcome = ClipLocateOriginal.run(item: item, in: service) { _ in
                // Simulate fresh capture updating same UUID with new fileIDs while picker was open.
                let fresh = ClipboardItem(type: .files, text: oldURL.path, detail: "Copied file",
                                          date: Date().addingTimeInterval(5), fileIDs: [freshID])
                service.recordCapture(fresh)
                return movedURL
            }
            guard case .refused(.stale, _) = outcome else {
                return XCTFail("expected .stale when recreated, got \(outcome)")
            }
            let live = try XCTUnwrap(service.items.first(where: { $0.id == item.id }))
            XCTAssertEqual(live.text, oldURL.path, "fresh capture must not be overwritten by stale picker")
            XCTAssertEqual(live.fileIDs, [freshID])
        }

        // C. Original moved back (clip already repaired / available) while picker is open.
        do {
            let oldURL = dir.appendingPathComponent("back.txt")
            let movedURL = dir.appendingPathComponent("back-moved.txt")
            try Data("BACK".utf8).write(to: oldURL)
            let board = TestDefaults.pasteboard()
            let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
            let item = try await capture([oldURL], service: service, board: board)
            try FileManager.default.moveItem(at: oldURL, to: movedURL)

            let outcome = ClipLocateOriginal.run(item: item, in: service) { _ in
                try? FileManager.default.moveItem(at: movedURL, to: oldURL)
                return oldURL
            }
            guard case .refused(.stale, _) = outcome else {
                return XCTFail("expected .stale when already available, got \(outcome)")
            }
            XCTAssertFalse(service.isMissing(item))
        }
    }

    // MARK: - 6. Strict eligibility (no legacy path-only, legacy ID, groups, copied images, or text)

    func testEligibilityExcludesLegacyClipsGroupsCopiedImagesAndText() async throws {
        let dir = try makeFolder()
        let file = dir.appendingPathComponent("old.txt")
        let moved = dir.appendingPathComponent("old-moved.txt")
        let second = dir.appendingPathComponent("second.txt")
        try Data("OLD".utf8).write(to: file)
        try Data("TWO".utf8).write(to: second)

        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let imagesDir = dir.appendingPathComponent("ClipImages", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, imagesDirectory: imagesDir)

        // Legacy path-only clip (`fileIDs == nil`)
        let legacyPathOnly = ClipboardItem(type: .files, text: file.path, detail: "Copied file", fileIDs: nil)
        // Legacy 16-byte inode-only identity (not stable v2)
        let legacyID = try XCTUnwrap(FileIdentity.legacy(for: file))
        let legacyInodeClip = ClipboardItem(type: .files, text: file.path, detail: "Copied file", fileIDs: [legacyID])
        // File group
        let groupClip = try await capture([file, second], service: service, board: board)
        // Copied-image data
        let cachedImg = imagesDir.appendingPathComponent("abc.png")
        try Data("PNG".utf8).write(to: cachedImg)
        let copiedImage = ClipboardItem(type: .images, text: cachedImg.path,
                                        detail: ClipboardService.copiedImageDetail,
                                        fileIDs: ClipboardItem.identities(of: [cachedImg.path]))
        // Plain text
        let textClip = ClipboardItem(type: .all, text: "hello", detail: "Copied text")

        for ineligible in [legacyPathOnly, legacyInodeClip, groupClip, copiedImage, textClip] {
            XCTAssertFalse(service.canLocateOriginal(ineligible),
                           "ineligible clip must not offer Locate Original: \(ineligible.detail ?? ineligible.text)")
        }

        // Verify locateOriginal refuses them and never backfills identity on legacy clips.
        service.addItem(legacyPathOnly)
        try FileManager.default.moveItem(at: file, to: moved)
        XCTAssertEqual(service.locateOriginal(id: legacyPathOnly.id, to: moved), .notEligible)
        XCTAssertNil(service.items.first(where: { $0.id == legacyPathOnly.id })?.fileIDs,
                     "old history must never have identity backfilled")
        XCTAssertEqual(service.locateOriginal(id: groupClip.id, to: moved), .notEligible)
    }

    // MARK: - 7. Native panel configuration & no render/scroll regression

    func testConfigurePanelAndNoRenderScrollRegressionWithMissingClips() throws {
        let dir = try makeFolder()
        let file = dir.appendingPathComponent("doc.pdf")
        try Data("PDF".utf8).write(to: file)
        let ids = try XCTUnwrap(ClipboardItem.identities(of: [file.path]))
        let item = ClipboardItem(type: .files, text: file.path, detail: "Copied file", fileIDs: ids)

        let panel = ClipLocateOriginal.configurePanel(for: item)
        XCTAssertFalse(panel.allowsMultipleSelection)
        XCTAssertTrue(panel.canChooseFiles)
        XCTAssertTrue(panel.canChooseDirectories)
        XCTAssertEqual(panel.title, L10n.s("Locate Original"))
        XCTAssertEqual(panel.prompt, L10n.s("Locate Original"))
        XCTAssertEqual(panel.directoryURL?.standardizedFileURL, dir.standardizedFileURL)
        XCTAssertEqual(panel.level, NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2))

        // Gone parent directory does not point directoryURL at a nonexistent folder.
        let goneParent = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        let goneItem = ClipboardItem(type: .files, text: goneParent.appendingPathComponent("doc.pdf").path,
                                     detail: "Copied file", fileIDs: ids)
        XCTAssertNotEqual(ClipLocateOriginal.configurePanel(for: goneItem).directoryURL?.standardizedFileURL,
                          goneParent.standardizedFileURL)

        // Render & scroll check with missing repairable clips + slow probe: 0 main-thread probe reads.
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var mainCalls = 0
            func bump() {
                if Thread.isMainThread { lock.lock(); mainCalls += 1; lock.unlock() }
            }
        }
        let counter = Counter()
        let slowProbe = ClipFileProbe(
            matchesIdentity: { r, u in counter.bump(); Thread.sleep(forTimeInterval: 0.02); return FileIdentity.matches(r, u) },
            fileExists: { p in counter.bump(); Thread.sleep(forTimeInterval: 0.02); return FileManager.default.fileExists(atPath: p) },
            isDirectory: { p in counter.bump(); Thread.sleep(forTimeInterval: 0.02); return ClipFileProbe.liveIsDirectory(p) }
        )
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard(), fileProbe: slowProbe)
        for i in 0..<12 {
            let f = dir.appendingPathComponent("miss-\(i).txt")
            try Data("m".utf8).write(to: f)
            let fIDs = try XCTUnwrap(ClipboardItem.identities(of: [f.path]))
            try FileManager.default.removeItem(at: f)
            service.addItem(ClipboardItem(type: .files, text: f.path, detail: "Copied file",
                                          date: Date().addingTimeInterval(-Double(i)), fileIDs: fIDs))
        }
        let store = ClipAvailabilityStore(probe: slowProbe, currentItems: { [weak service] in service?.items ?? [] })
        for layout in ["New clipboard", "Classic"] {
            let view = IslandClipboardView(clipboard: service, island: IslandState(), availability: store,
                                           layoutOverride: layout, showSourceOverride: false)
            let timer = LayoutTimer()
            let (w, h) = host(view)
            h.layoutSubtreeIfNeeded(); w.displayIfNeeded()
            let elapsed = timer.elapsed()
            w.close()
            print(String(format: "CLIP_LOCATE_RENDER layout=%@ wall=%.1fms cpu=%.1fms", layout, elapsed.wall, elapsed.cpu))
            XCTAssertLessThan(elapsed.cpu, 400, "Locate Original UI in \(layout) must not block render (wall \(elapsed.wall)ms)")
        }
        store.cancelAll()
        XCTAssertEqual(counter.mainCalls, 0, "Locate Original eligibility & UI do zero main-thread disk reads")
    }

    // MARK: - Helpers

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ClipLocate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func capture(_ urls: [URL], service: ClipboardService, board: NSPasteboard) async throws -> ClipboardItem {
        board.clearContents()
        XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
        return try XCTUnwrap(service.items.first)
    }

    private func fileURLs(on board: NSPasteboard) -> [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private func replace(_ url: URL, in dir: URL) throws {
        let away = dir.appendingPathComponent("Away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
        try Data("REPLACEMENT".utf8).write(to: url)
    }

    private func host(_ view: IslandClipboardView) -> (NSWindow, NSHostingView<AnyView>) {
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let hosting = NSHostingView(rootView: AnyView(view.padding(18).environment(\.colorScheme, .dark)))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for availability update")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

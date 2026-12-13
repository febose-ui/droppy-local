import AppKit
import Foundation
import os
import XCTest
@testable import DroppyApp

/// Pass 4 regression tests: the documented OPEN items from pass 3 —
/// basket delivery instead of the dead tray key, the inclusive vacated-area
/// pointer test, multiline quoted CSV, localized Settings search and a live
/// Droplet Store row.
@MainActor
final class Pass4Tests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: - tray-dest: outside-app deliveries park in a Basket slot

    /// `droppy-local://add/tray` parses to `.addToTray`; handling it must reach
    /// the shared Basket delivery, not a dead store.
    func testAddToTrayCommandReachesBasketDelivery() {
        var delivered: [[URL]] = []
        let handler = DroppyURLActionHandler()
        handler.deliver = { urls in delivered.append(urls) }

        let file = URL(fileURLWithPath: "/tmp/pass4.txt")
        let command = DroppyURLRouter.parse("droppy-local://add/tray?url=file:///tmp/pass4.txt")
        XCTAssertEqual(command, .success(.addToTray(files: [file])))
        if case .success(let parsed) = command { handler.handle(parsed) }
        XCTAssertEqual(delivered, [[file]])
    }

    /// With no running controller, a delivery persists into a Basket slot key —
    /// and never into `shelf.tray.v1`, the page removed in the Pass 1 declutter.
    func testDeliveryWithoutControllerParksInSlotZero() throws {
        let domain = TestDefaults.make().defaults
        let file = try makeFile()
        let result = BasketDelivery.add([file], defaults: domain)

        XCTAssertEqual(result.slot, 0)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: domain).map(\.path), [file.path])
        XCTAssertNil(domain.data(forKey: ShelfTrayStore.mainTrayKey),
                     "nothing may be written to the dead tray key")
        for slot in 1..<BasketSlots.maximum {
            XCTAssertTrue(BasketDelivery.persistedItems(slot: slot, in: domain).isEmpty)
        }
    }

    /// A second delivery lands in the smallest already-parked slot so files
    /// stay together, and a repeat path is deduped across every slot.
    func testDeliveryGroupsAndDedupesAcrossSlots() throws {
        let domain = TestDefaults.make().defaults
        let first = try makeFile()
        let other = try makeFile()

        // Seed slot 2 through the same persisted shape the controller writes.
        ShelfTrayStore(defaults: domain,
                       key: BasketSlots.storeKey(forSlot: 2),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 2)).add([first])

        let join = BasketDelivery.add([other], defaults: domain)
        XCTAssertEqual(join.slot, 2, "a delivery joins the smallest parked slot")
        XCTAssertEqual(join.added, 1)
        let dup = BasketDelivery.add([first], defaults: domain)
        XCTAssertEqual(dup.added, 0, "the same path in another slot is not parked twice")
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 2, in: domain).count, 2)
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: domain).count, 0)
    }

    /// Through a running controller's own stores the slot choice is the one a
    /// shake would make, on the same dedupe identity the stores use.
    func testDeliveryThroughStoresPicksTheShakeSlot() throws {
        let domain = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: domain,
                           key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let parked = try makeFile()
        stores[1].add([parked])
        let fresh = try makeFile()

        // One visible empty basket wins over a parked one, like a shake.
        let pick = BasketDelivery.deliver([fresh], into: stores, visible: [0], filled: [1], defaults: domain)
        XCTAssertEqual(pick.slot, 0)
        XCTAssertEqual(pick.added, 1)
        XCTAssertEqual(stores[0].items.map(\.path), [fresh.path])

        // The same file offered again is skipped on its original path.
        let dup = BasketDelivery.deliver([parked], into: stores, visible: [0], filled: [0, 1], defaults: domain)
        XCTAssertEqual(dup.added, 0)
        XCTAssertEqual(stores[1].items.count, 1)
    }

    /// With no running controller, one batch offering the same file twice is
    /// one accepted input and one parked file. A mixed batch still skips a
    /// preexisting path, keeps first-seen input order, and a failed-copy
    /// placeholder in another slot never blocks the retry.
    func testPersistedFallbackCountsUniqueAcceptedInputURLs() throws {
        let duplicateDomain = TestDefaults.make().defaults
        let duplicateFolder = try makeDeliveryFolder()
        let same = try makeFile(named: "same.txt", in: duplicateFolder)

        let duplicate = BasketDelivery.add([same, same], defaults: duplicateDomain)
        XCTAssertEqual(duplicate.slot, 0)
        XCTAssertEqual(duplicate.added, 1, "duplicate input URLs count once")
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: duplicateDomain).map(\.path), [same.path],
                       "duplicate input URLs park once")

        let mixedDomain = TestDefaults.make().defaults
        let mixedFolder = try makeDeliveryFolder()
        let preexisting = try makeFile(named: "preexisting.txt", in: mixedFolder)
        let firstNew = try makeFile(named: "first-new.txt", in: mixedFolder)
        let secondNew = try makeFile(named: "second-new.txt", in: mixedFolder)
        ShelfTrayStore(defaults: mixedDomain,
                       key: BasketSlots.storeKey(forSlot: 2),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 2)).add([preexisting])

        let mixed = BasketDelivery.add([preexisting, firstNew, secondNew, firstNew], defaults: mixedDomain)
        XCTAssertEqual(mixed.slot, 2)
        XCTAssertEqual(mixed.added, 2, "preexisting and duplicate input URLs are not accepted again")
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 2, in: mixedDomain).map(\.path),
                       [firstNew.path, secondNew.path, preexisting.path],
                       "accepted input keeps its first-seen order ahead of the parked file")

        let retryDomain = TestDefaults.make().defaults
        let retryFolder = try makeDeliveryFolder()
        let anchor = try makeFile(named: "anchor.txt", in: retryFolder)
        let retry = try makeFile(named: "retry.txt", in: retryFolder)
        ShelfTrayStore(defaults: retryDomain,
                       key: BasketSlots.storeKey(forSlot: 0),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0)).add([anchor])
        retryDomain.set(try JSONEncoder().encode([ShelfTrayStore.Item(path: retry.path, copyFailed: true)]),
                        forKey: BasketSlots.storeKey(forSlot: 1))

        let retryResult = BasketDelivery.add([retry, retry], defaults: retryDomain)
        XCTAssertEqual(retryResult.slot, 0)
        XCTAssertEqual(retryResult.added, 1, "a cross-slot failed-copy placeholder leaves the retry acceptable")
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: retryDomain).map(\.path),
                       [retry.path, anchor.path])
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 1, in: retryDomain).first?.copyFailed, true,
                       "the unrelated placeholder is not rewritten by a delivery into another slot")
    }

    /// Through the running controller's stores the same input contract holds:
    /// count unique accepted URLs in first-seen order, while failed-copy
    /// placeholders remain retryable across slots.
    func testRunningStoreDeliveryCountsUniqueAcceptedInputURLs() throws {
        let duplicateDomain = TestDefaults.make().defaults
        let duplicateFolder = try makeDeliveryFolder()
        let same = try makeFile(named: "same.txt", in: duplicateFolder)
        let duplicateStores = makeStores(defaults: duplicateDomain)

        let duplicate = BasketDelivery.deliver([same, same], into: duplicateStores,
                                               visible: [0], filled: [], defaults: duplicateDomain)
        XCTAssertEqual(duplicate.slot, 0)
        XCTAssertEqual(duplicate.added, 1, "duplicate input URLs count once")
        XCTAssertEqual(duplicateStores[0].items.map(\.path), [same.path],
                       "duplicate input URLs park once")

        let mixedDomain = TestDefaults.make().defaults
        let mixedFolder = try makeDeliveryFolder()
        let preexisting = try makeFile(named: "preexisting.txt", in: mixedFolder)
        let firstNew = try makeFile(named: "first-new.txt", in: mixedFolder)
        let secondNew = try makeFile(named: "second-new.txt", in: mixedFolder)
        let mixedStores = makeStores(defaults: mixedDomain)
        mixedStores[1].add([preexisting])

        let mixed = BasketDelivery.deliver([preexisting, firstNew, secondNew, firstNew], into: mixedStores,
                                           visible: [0], filled: [1], defaults: mixedDomain)
        XCTAssertEqual(mixed.slot, 0)
        XCTAssertEqual(mixed.added, 2, "preexisting and duplicate input URLs are not accepted again")
        XCTAssertEqual(mixedStores[0].items.map(\.path), [firstNew.path, secondNew.path],
                       "accepted input keeps its first-seen order")
        XCTAssertEqual(mixedStores[1].items.map(\.path), [preexisting.path])

        let retryDomain = TestDefaults.make().defaults
        let retryFolder = try makeDeliveryFolder()
        let anchor = try makeFile(named: "anchor.txt", in: retryFolder)
        let retry = try makeFile(named: "retry.txt", in: retryFolder)
        retryDomain.set(try JSONEncoder().encode([ShelfTrayStore.Item(path: retry.path, copyFailed: true)]),
                        forKey: BasketSlots.storeKey(forSlot: 1))
        let retryStores = makeStores(defaults: retryDomain)
        retryStores[0].add([anchor])

        let retryResult = BasketDelivery.deliver([retry, retry], into: retryStores,
                                                 visible: [], filled: [0, 1], defaults: retryDomain)
        XCTAssertEqual(retryResult.slot, 0)
        XCTAssertEqual(retryResult.added, 1, "a cross-slot failed-copy placeholder leaves the retry acceptable")
        XCTAssertEqual(retryStores[0].items.map(\.path), [retry.path, anchor.path])
        XCTAssertEqual(retryStores[1].items.first?.copyFailed, true,
                       "the unrelated placeholder is not rewritten by a delivery into another slot")
    }

    /// `tray.list` reports the union of every slot, newest first.
    func testBasketItemsUnionsEverySlotNewestFirst() throws {
        let domain = TestDefaults.make().defaults
        let older = try makeFile()
        let newer = try makeFile()
        ShelfTrayStore(defaults: domain,
                       key: BasketSlots.storeKey(forSlot: 0),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
            .add([older], now: Date(timeIntervalSince1970: 100))
        ShelfTrayStore(defaults: domain,
                       key: BasketSlots.storeKey(forSlot: 3),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 3))
            .add([newer], now: Date(timeIntervalSince1970: 200))

        XCTAssertEqual(BasketDelivery.items(in: domain).map(\.path), [newer.path, older.path])
    }

    /// The MCP `tray.*` tools park in the Basket and report it in their reply.
    func testMCPTrayAddParksInTheBasketAndListsIt() throws {
        let domain = TestDefaults.make().defaults
        let provider = DefaultMCPToolProvider(defaults: domain)
        let file = try makeFile()

        let add = try provider.perform(name: "tray.add", arguments: ["paths": [file.path]])
        let text = ((add.payload["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        XCTAssertTrue(text.contains("Basket"), "the reply names the real destination: \(text)")
        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: domain).map(\.path), [file.path])
        XCTAssertNil(domain.data(forKey: ShelfTrayStore.mainTrayKey))

        let list = try provider.perform(name: "tray.list", arguments: [:])
        let items = (list.payload["structuredContent"] as? [String: Any])?["items"] as? [[String: Any]]
        XCTAssertEqual(items?.first?["path"] as? String, file.path)
    }

    /// Every reply the transport writes is one complete JSON line — concurrent
    /// handlers share the same FileHandle, so writes go through one serial
    /// queue and two large replies can never interleave on the pipe.
    func testStdioRepliesStayWholeUnderConcurrency() async throws {
        let input = Pipe()
        let output = Pipe()
        let pad = String(repeating: "x", count: 4_000) // > PIPE_BUF, so unsynchronised writes could interleave
        let transport = MCPStdioTransport(
            input: input.fileHandleForReading,
            output: output.fileHandleForWriting,
            handler: { request in
                // Finish in a different order than the requests arrived.
                try? await Task.sleep(nanoseconds: UInt64.random(in: 0...4_000_000))
                let id = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any]
                let number = id?["id"] as? Int ?? -1
                return Data("{\"id\":\(number),\"pad\":\"\(pad)\"}".utf8)
            })
        transport.start()
        defer { transport.stop() }

        let count = 8
        var requests = Data()
        for id in 0..<count { requests.append(Data("{\"id\":\(id)}\n".utf8)) }
        try input.fileHandleForWriting.write(contentsOf: requests)

        // Wait until every reply has been written, then read the pipe to EOF —
        // `read(upToCount:)` returns nil spuriously on this platform's pipes,
        // so the harness drains once the write end is closed instead.
        let deadline = Date().addingTimeInterval(15)
        while transport.writesCompleted < count, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try output.fileHandleForWriting.close()
        let received = output.fileHandleForReading.readDataToEndOfFile()
        let lines = received.split(separator: 0x0A)

        XCTAssertEqual(lines.count, count, "every request gets exactly one reply line")
        var seen = Set<Int>()
        for line in lines {
            let object = try XCTUnwrap(
                (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                "a reply line must be intact JSON, not interleaved bytes")
            XCTAssertEqual(object["pad"] as? String, pad)
            seen.insert(try XCTUnwrap(object["id"] as? Int))
        }
        XCTAssertEqual(seen, Set(0..<count))
        XCTAssertEqual(transport.writeErrors, 0)
        try? input.fileHandleForWriting.close()
    }


    /// Stop owns pending request tasks: the handler is cancelled, its reply is
    /// never enqueued after the write epoch turns, and the transport does not
    /// retain a completed request handle.
    func testStdioStopCancelsInFlightRequestAndPreventsLateWrite() async throws {
        let input = Pipe()
        let output = Pipe()
        let started = OSAllocatedUnfairLock(initialState: false)
        let transport = MCPStdioTransport(
            input: input.fileHandleForReading,
            output: output.fileHandleForWriting,
            handler: { _ in
                started.withLock { $0 = true }
                for _ in 0..<200 where !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                return Data("{\"id\":1}".utf8)
            })
        transport.start()
        try input.fileHandleForWriting.write(contentsOf: Data("{\"id\":1}\n".utf8))

        let startDeadline = Date().addingTimeInterval(5)
        while !started.withLock({ $0 }), Date() < startDeadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(started.withLock { $0 }, "the request handler must be in flight")

        transport.stop()
        let finishDeadline = Date().addingTimeInterval(5)
        while transport.activeRequestCount != 0, Date() < finishDeadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(transport.activeRequestCount, 0)
        XCTAssertEqual(transport.writesCompleted, 0, "a cancelled reply must not be written after stop")
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForWriting.close()
    }

    // MARK: - island-pointer: the vacated area uses the inclusive test

    /// A pointer resting exactly on the vacated frame's top edge still counts —
    /// `NSRect.contains` excluded that edge, which is where the pointer sits
    /// at the top of the screen.
    func testVacatedAreaIncludesItsTopEdge() {
        let guardFrame = NSRect(x: 100, y: 100, width: 200, height: 60)
        let topEdge = NSPoint(x: 200, y: 160) // x inside, y == maxY
        let now = Date()

        XCTAssertTrue(NotchPanel.vacatedAreaContains(topEdge, guardFrame: guardFrame,
                                                     lastInteraction: now, now: now))
        XCTAssertFalse(guardFrame.contains(topEdge), "the assertion rests on contains excluding this point")

        // Bottom edge stays inside too; a point beyond the margin is out.
        XCTAssertTrue(NotchPanel.vacatedAreaContains(NSPoint(x: 200, y: 100), guardFrame: guardFrame,
                                                     lastInteraction: now, now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaContains(NSPoint(x: 500, y: 500), guardFrame: guardFrame,
                                                      lastInteraction: now, now: now))
        // No frame, or an expired second of grace, never holds the panel open.
        XCTAssertFalse(NotchPanel.vacatedAreaContains(topEdge, guardFrame: nil,
                                                      lastInteraction: now, now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaContains(topEdge, guardFrame: guardFrame,
                                                      lastInteraction: now.addingTimeInterval(-2), now: now))
    }

    /// The closed-pill hot zone and the basket's panel-under-pointer check
    /// call `pointerHolds` with margin 0 — the edges stay inclusive, so a
    /// pointer on the display's top row still counts.
    func testPointerHoldsWithZeroMarginIncludesTheTopEdge() {
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 30)
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 720, y: 30), frame: frame, margin: 0))
        XCTAssertFalse(frame.contains(NSPoint(x: 720, y: 30)),
                       "the assertion rests on NSRect.contains excluding the top edge")
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 720, y: 31), frame: frame, margin: 0))
    }

    // MARK: - clips-csv: quoted fields keep their newlines

    /// A quoted field's embedded newline is part of the clip, not a record
    /// break — splitting the file on "\n" first used to tear one clip in two.
    func testCSVImportKeepsNewlinesInsideQuotedFields() {
        let csv = "text\n\"line one\nline two\"\n\"single\"\n"
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(csv.utf8)),
                       ["line one\nline two", "single"])
    }

    /// Escaped quotes and CRLF endings survive inside a multiline field too;
    /// line endings normalize to "\n" the same way the old reader did.
    func testCSVImportHandlesEscapedQuotesAndCRLFInMultilineFields() {
        let csv = "clipboardText,other\r\n\"say \"\"hi\"\"\r\nthen go\",1\r\n\"plain\",2\r\n"
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(csv.utf8)),
                       ["say \"hi\"\nthen go", "plain"])
    }

    /// A UTF-8 BOM sits on the header's first column name and is not
    /// whitespace, so an exported file with one used to import nothing.
    func testCSVImportIgnoresALeadingBOM() {
        let csv = "\u{FEFF}text\n\"one\"\n"
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(csv.utf8)), ["one"])
    }

    /// A quoted multiline field in a middle column is still picked up, and
    /// empty cells are skipped.
    func testCSVImportPicksTheTextColumnWithMultilineCells() {
        let csv = "other,Text\n1,\"a\nb\"\n2,\n3,\"c\"\n"
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(csv.utf8)), ["a\nb", "c"])
    }

    /// Protected-original copies live in per-slot `BasketCopiesN` folders now,
    /// not the removed tray's `TrayCopies` — the cleaner must offer them.
    func testCleanerOffersExistingBasketCopiesFolders() throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("pass4-support-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent(BasketSlots.copiesFolderName(forSlot: 2)),
            withIntermediateDirectories: true)

        XCTAssertTrue(CleanerAllowList.isAllowed(
            relativePath: BasketSlots.copiesFolderName(forSlot: 1), root: .applicationSupport))
        let targets = CleanerDroplet.collect(supportPath: support.path, cachePath: support.path)
        XCTAssertTrue(targets.contains {
            $0.relativePath == BasketSlots.copiesFolderName(forSlot: 2)
        }, "an existing slot folder must be offered for cleaning")
        XCTAssertFalse(targets.contains {
            $0.relativePath == BasketSlots.copiesFolderName(forSlot: 0)
        }, "a slot folder that doesn't exist stays off the list")
    }

    // MARK: - settings-i18n: keyword search and imported language

    /// Every route's keyword blob is a catalog key with a real pt-PT value, so
    /// the sidebar search has localized words to match against.
    func testEverySettingsKeywordListIsLocalized() {
        for route in SettingsRoute.allCases {
            let entry = L10n.catalog[route.keywords]
            let pt = entry?["pt-PT"]
            XCTAssertFalse((pt ?? "").isEmpty, "\(route.rawValue) keywords need a pt-PT catalog value")
        }
    }

    /// Searching a pt-PT keyword finds its pane, and folding means the same
    /// query works without the accent.
    func testSidebarSearchMatchesLocalizedKeywords() {
        L10n.applyOverride("pt-PT")
        defer { L10n.applyOverride(nil) }

        let model = SettingsModel()
        model.search = "háptico"
        XCTAssertTrue(model.matches(.general), "a translated keyword must find its pane")
        model.search = "haptico"
        XCTAssertTrue(model.matches(.general), "diacritic folding keeps the unaccented spelling working")
        model.search = "meteorologia"
        XCTAssertTrue(model.matches(.dropletsParity), "pt-PT for 'weather' lands on the parity pane")
        model.search = "definitely-not-a-word"
        XCTAssertFalse(model.matches(.general))
    }

    /// An imported `settings.language` is re-applied through the injectable
    /// seam with the value just written — in the app that closure is
    /// `L10n.applyOverride`, so the window relocalizes without a relaunch.
    func testImportReappliesTheImportedLanguage() throws {
        let domain = TestDefaults.make().defaults
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("pass4-settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        try Data("{\"settings.language\":\"pt-PT\",\"settings.clipboard.enabled\":true}".utf8).write(to: file)
        var applied: [String] = []
        try SettingsTransfer.importSettings(from: file, defaults: domain) { applied.append($0) }
        XCTAssertEqual(applied, ["pt-PT"])
        XCTAssertEqual(domain.string(forKey: SettingsKey.language), "pt-PT")

        // A file with no language key leaves the locale alone.
        try Data("{\"settings.clipboard.enabled\":false}".utf8).write(to: file)
        applied.removeAll()
        try SettingsTransfer.importSettings(from: file, defaults: domain) { applied.append($0) }
        XCTAssertTrue(applied.isEmpty)
    }

    // MARK: - store-polish: the row follows the settings key

    /// A store row's state is a live read of its enable key: an out-of-band
    /// write (Settings › Droplets, an import, a reset) flips the same model
    /// the Install/Remove label is drawn from.
    func testDropletToggleStateFollowsOutOfBandWrites() async throws {
        let domain = TestDefaults.make().defaults
        let key = "settings.test.pass4Droplet"
        let state = DropletToggleState(key: key, defaults: domain)
        XCTAssertFalse(state.on)

        // An out-of-band write, picked up by the defaults observer.
        domain.set(true, forKey: key)
        let deadline = Date().addingTimeInterval(10)
        while !state.on, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(state.on, "the row must notice a defaults change it did not make")

        // The row's own write goes through the key and notifies the droplet.
        var notified: [String] = []
        state.set(false) { notified.append($0) }
        XCTAssertFalse(state.on)
        XCTAssertEqual(notified, [key])
        XCTAssertFalse(domain.bool(forKey: key))

        // nil-key rows (pages, "Coming later") carry no observer and stay off.
        let noKey = DropletToggleState(key: nil, defaults: domain)
        XCTAssertFalse(noKey.on)
        XCTAssertEqual(noKey.key, "")
    }

    // MARK: - Helpers

    private static var fileCounter = 0

    private func makeDeliveryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("pass4-delivery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func makeFile(named name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("pass4".utf8).write(to: url)
        return url
    }

    private func makeStores(defaults: UserDefaults) -> [ShelfTrayStore] {
        (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults,
                           key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
    }

    @discardableResult
    private func makeFile() throws -> URL {
        Self.fileCounter += 1
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pass4-\(Self.fileCounter)-\(UUID().uuidString).txt")
        try "pass4".write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

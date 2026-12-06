import AppKit
import XCTest
@testable import DroppyApp

/// A file clip records which file it copied. When a different file later
/// sits at that path, or the original is gone, Clips offers nothing rather
/// than the replacement. Synthetic files in temporary folders and named
/// pasteboards only; the real clipboard is never read or written.
@MainActor
final class ClipboardFileIdentityTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ClipIdentity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    /// Copy files on a named pasteboard and let the service capture them.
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

    /// Move the original away and put a different file at its path.
    private func replace(_ url: URL, in dir: URL) throws {
        let away = dir.appendingPathComponent("Away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
        try Data("REPLACEMENT".utf8).write(to: url)
    }

    // MARK: - Reproduction (failed before the fix)

    /// Fails before the fix: the clip copied the replacement's URL.
    func testCopiedFileReplacedAtItsPathIsNotOffered() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("report.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture([file], service: service, board: board)

        try replace(file, in: dir)
        XCTAssertTrue(service.isMissing(item), "the file at the path isn't the one that was copied")
        board.clearContents(); board.setString("keep fixture", forType: .string)
        service.copyToClipboard(item)
        XCTAssertEqual(board.string(forType: .string), "keep fixture", "the clipboard is left alone")
        XCTAssertEqual(fileURLs(on: board), [], "the replacement is never put on the clipboard")
    }

    /// Fails before the fix: one replaced member and the whole group still copied.
    func testGroupWithOneReplacedMemberIsNotOfferedAtAll() async throws {
        let dir = try folder()
        let files = ["a.txt", "b.txt"].map { dir.appendingPathComponent($0) }
        for file in files { try Data("ORIGINAL \(file.lastPathComponent)".utf8).write(to: file) }
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture(files, service: service, board: board)
        XCTAssertEqual(item.fileURLs, files)

        try replace(files[1], in: dir)
        XCTAssertTrue(service.isMissing(item))
        board.clearContents(); board.setString("keep fixture", forType: .string)
        service.copyToClipboard(item)
        XCTAssertEqual(board.string(forType: .string), "keep fixture", "no half copy, no substitute")
        XCTAssertEqual(fileURLs(on: board), [])
        XCTAssertNil(item.verifiedFileURLs, "the group's drag and file actions get nothing")
        let drag = TrayDragSource.SourceView()
        drag.url = files[0]
        drag.additionalURLs = [files[1]]
        drag.urlProvider = { item.verifiedFileURLs ?? [] }
        XCTAssertEqual(drag.actionURLs(), [], "the group drag carries no file at all")
        XCTAssertNil(NoteCapture.draft(clip: item), "Save to Notes never bookmarks the replacement")
    }

    // MARK: - Fixed behaviour

    /// The control: the copied file still at its path is offered as before.
    func testOriginalAtItsPathIsOffered() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("report.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture([file], service: service, board: board)

        XCTAssertEqual(item.fileIDs?.count, 1)
        XCTAssertEqual(item.fileIDs?.first, FileIdentity.current(for: file))
        XCTAssertFalse(service.isMissing(item))
        XCTAssertEqual(item.verifiedFileURLs, [file])
        XCTAssertTrue(service.copyToClipboard(item))
        XCTAssertEqual(fileURLs(on: board).map(\.standardizedFileURL), [file.standardizedFileURL])
    }

    /// The original was moved away and nothing took its path.
    func testMissingOriginalIsRefused() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("report.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture([file], service: service, board: board)
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("elsewhere.txt"))

        XCTAssertTrue(service.isMissing(item))
        board.clearContents(); board.setString("keep fixture", forType: .string)
        XCTAssertFalse(service.copyToClipboard(item))
        XCTAssertEqual(board.string(forType: .string), "keep fixture", "not even the path as text")
        XCTAssertNil(item.verifiedFileURLs)
    }

    /// Every member still the one copied: the whole group copies.
    func testGroupWithEveryOriginalCopiesEveryFile() async throws {
        let dir = try folder()
        let files = ["a.txt", "b.txt", "c.txt"].map { dir.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture(files, service: service, board: board)

        XCTAssertEqual(item.fileIDs?.count, 3)
        XCTAssertEqual(item.verifiedFileURLs, files)
        XCTAssertTrue(service.copyToClipboard(item))
        XCTAssertEqual(fileURLs(on: board).map(\.standardizedFileURL), files.map(\.standardizedFileURL))
    }

    /// A deleted member also fails the whole group.
    func testGroupWithOneMissingMemberIsNotOffered() async throws {
        let dir = try folder()
        let files = ["a.txt", "b.txt"].map { dir.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture(files, service: service, board: board)
        try FileManager.default.removeItem(at: files[0])

        XCTAssertTrue(service.isMissing(item))
        board.clearContents(); board.setString("keep fixture", forType: .string)
        XCTAssertFalse(service.copyToClipboard(item))
        XCTAssertEqual(fileURLs(on: board), [])
    }

    /// Identities are saved with the history and checked after a relaunch.
    func testIdentityRoundTripsThroughSavedHistory() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("report.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        let item = try await capture([file], service: service, board: board)
        let recorded = try XCTUnwrap(item.fileIDs)

        let relaunched = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        let loaded = try XCTUnwrap(relaunched.items.first { $0.id == item.id })
        XCTAssertEqual(loaded.fileIDs, recorded)
        XCTAssertFalse(relaunched.isMissing(loaded))

        try replace(file, in: dir)
        XCTAssertTrue(relaunched.isMissing(loaded))
        board.clearContents(); board.setString("keep fixture", forType: .string)
        XCTAssertFalse(relaunched.copyToClipboard(loaded))
        XCTAssertEqual(fileURLs(on: board), [])
    }

    /// History saved before identities existed still loads and keeps the
    /// plain does-the-path-exist check; a file now at that path is never
    /// taken as proof, so no identity is filled in from it.
    func testLegacyEntryDecodesWithoutIdentityAndIsNotBackfilled() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("old.txt")
        try Data("whatever is here now".utf8).write(to: file)
        let id = UUID()
        let legacy: [[String: Any]] = [[
            "id": id.uuidString, "type": "files", "text": file.path, "detail": "Copied file",
            "date": Date().timeIntervalSinceReferenceDate, "isStarred": false, "isPinned": false,
        ]]
        let defaults = TestDefaults.make().defaults
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "droppy.clipboard.v1")
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)

        let item = try XCTUnwrap(service.items.first { $0.id == id })
        XCTAssertNil(item.fileIDs)
        XCTAssertFalse(service.isMissing(item), "readable as before")
        XCTAssertTrue(service.copyToClipboard(item), "unchanged legacy behaviour")
        XCTAssertEqual(fileURLs(on: board).map(\.standardizedFileURL), [file.standardizedFileURL])

        let saved = try XCTUnwrap(defaults.data(forKey: "droppy.clipboard.v1"))
        let decoded = try JSONDecoder().decode([ClipboardItem].self, from: saved)
        XCTAssertNil(decoded.first { $0.id == id }?.fileIDs, "no identity backfilled from the file at the path")
        let json = try XCTUnwrap(String(data: saved, encoding: .utf8))
        XCTAssertFalse(json.contains("fileIDs"), "older entries stay in the older shape")

        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(service.isMissing(item), "a legacy missing file still reads as missing")
    }

    /// Copying the path again is a fresh capture: the clip takes the
    /// identity of the file the user just copied.
    func testCopyingThePathAgainRecordsTheNewFile() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("report.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let first = try await capture([file], service: service, board: board)
        try replace(file, in: dir)
        XCTAssertTrue(service.isMissing(first))

        let again = try await capture([file], service: service, board: board)
        XCTAssertEqual(service.items.filter { $0.text == file.path }.count, 1, "still one clip")
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(again.fileIDs?.first, FileIdentity.current(for: file))
        XCTAssertFalse(service.isMissing(again))
    }

    /// Files added with + or dropped on Clips record their identity too.
    func testAddedFilesRecordTheirIdentity() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("added.txt")
        try Data("ORIGINAL".utf8).write(to: file)
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        service.addFiles([file])
        let item = try XCTUnwrap(service.items.first)
        XCTAssertEqual(item.fileIDs?.count, 1)
        XCTAssertFalse(service.isMissing(item))

        try replace(file, in: dir)
        XCTAssertTrue(service.isMissing(item))
        XCTAssertFalse(service.copyToClipboard(item))
    }

    /// Text clips carry no identity and copy exactly as before.
    func testTextClipsAreUnchanged() async throws {
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents()
        board.setString("https://example.com/plain", forType: .string)
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        let item = try XCTUnwrap(service.items.first)
        XCTAssertEqual(item.type, .all)
        XCTAssertNil(item.fileIDs)
        XCTAssertNil(item.verifiedFileURLs)
        XCTAssertFalse(service.isMissing(item))
        board.clearContents()
        XCTAssertTrue(service.copyToClipboard(item))
        XCTAssertEqual(board.string(forType: .string), "https://example.com/plain")
        XCTAssertNotNil(NoteCapture.draft(clip: item))
    }

    // MARK: - FileIdentity

    func testFileIdentityMatchesTheSameFileOnly() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        let recorded = try XCTUnwrap(FileIdentity.current(for: file))
        XCTAssertTrue(recorded.hasPrefix("v2:"))
        XCTAssertEqual(FileIdentity.matches(recorded, file), true)

        let renamed = dir.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: file, to: renamed)
        XCTAssertEqual(FileIdentity.matches(recorded, renamed), true, "a rename keeps it")
        XCTAssertNil(FileIdentity.matches(recorded, file), "nothing there to read")

        try Data("a".utf8).write(to: file)
        XCTAssertEqual(FileIdentity.matches(recorded, file), false, "same name and bytes, different file")
        XCTAssertEqual(FileIdentity.matches("garbage", file), false)
        XCTAssertEqual(FileIdentity.matches("v2:not-a-volume:1", file), false)
    }

    /// The older form is read by its file number; its volume half changes
    /// on every mount and is ignored.
    func testOlderIdentityIsReadByFileNumber() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        var raw = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(FileIdentity.legacy(for: file))))
        XCTAssertEqual(raw.count, 16)
        XCTAssertEqual(FileIdentity.legacyFileNumber(raw.base64EncodedString()),
                       try file.resourceValues(forKeys: [.fileIdentifierKey]).fileIdentifier)
        raw.replaceSubrange(8..<16, with: Data(repeating: 0x5A, count: 8))
        XCTAssertEqual(FileIdentity.matches(raw.base64EncodedString(), file), true)
        let other = dir.appendingPathComponent("b.txt")
        try Data("b".utf8).write(to: other)
        XCTAssertEqual(FileIdentity.matches(raw.base64EncodedString(), other), false)
    }

    /// Known limit, recorded so it isn't mistaken for a bug: an editor's
    /// safe-save writes a new file and swaps it in, so the document reads
    /// as a different file and is refused rather than guessed at.
    func testSafeSavedDocumentReadsAsADifferentFile() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("doc.txt")
        try Data("v1".utf8).write(to: file)
        let recorded = try XCTUnwrap(FileIdentity.current(for: file))
        try "v2".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(FileIdentity.matches(recorded, file), false)
    }
}

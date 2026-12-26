import AppKit
import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import DroppyApp

/// Pure checks for the clipboard parity work; live pasteboard and Keychain
/// behaviour is left to the lead's manual check.
@MainActor
final class ClipboardParityTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: - Rich text

    func testHTMLSanitizationRemovesScriptsRemoteImagesAndUnsafeLinks() throws {
        let html = """
        <html><body>
        <script>window.bad = 1;</script>
        <p>Hello <b>world</b></p>
        <img src="https://example.com/pixel.png">
        <a href="javascript:bad()">unsafe link</a>
        <a href="https://example.com/notes">notes</a>
        </body></html>
        """
        let capture = try XCTUnwrap(RichTextClipboard.capture(data: Data(html.utf8), source: .html))
        XCTAssertTrue(capture.plainText.contains("Hello"))
        XCTAssertTrue(capture.plainText.contains("world"))
        XCTAssertFalse(capture.plainText.contains("window.bad"))
        let rtf = try XCTUnwrap(capture.rtfData)
        let rich = try XCTUnwrap(RichTextClipboard.attributedString(fromRTFBase64: rtf.base64EncodedString()))
        let full = NSRange(location: 0, length: rich.length)
        var attachments = 0
        var unsafeLinks = 0
        rich.enumerateAttribute(.attachment, in: full, options: []) { value, _, _ in
            if value != nil { attachments += 1 }
        }
        rich.enumerateAttribute(.link, in: full, options: []) { value, _, _ in
            if let url = value as? URL, url.scheme?.lowercased() == "javascript" { unsafeLinks += 1 }
        }
        XCTAssertEqual(attachments, 0)
        XCTAssertEqual(unsafeLinks, 0)
    }

    func testRichPayloadAndSourceAreCapped() {
        let huge = String(repeating: "A", count: RichTextClipboard.maximumCharacters + 2_000)
        let capture = RichTextClipboard.capture(data: Data("<html><body><p>\(huge)</p></body></html>".utf8), source: .html)
        XCTAssertEqual(capture?.plainText.count, RichTextClipboard.maximumCharacters)
        XCTAssertLessThanOrEqual(capture?.rtfData?.count ?? 0, RichTextClipboard.maximumRTFBytes)
        XCTAssertNil(RichTextClipboard.capture(
            data: Data(repeating: 0x41, count: RichTextClipboard.maximumSourceBytes + 1), source: .html))
    }

    func testLegacyClipboardItemDecodesWithoutTheRichField() throws {
        let current = ClipboardItem(type: .all, text: "old clip")
        let encoded = try JSONEncoder().encode(current)
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "richRTFBase64")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ClipboardItem.self, from: legacy)
        XCTAssertNil(decoded.richRTFBase64)
        XCTAssertEqual(decoded.text, "old clip")

        var withRich = current
        withRich.richRTFBase64 = "YWJj"
        let again = try JSONDecoder().decode([ClipboardItem].self, from: try JSONEncoder().encode([withRich])).first
        XCTAssertEqual(again?.richRTFBase64, "YWJj")
    }

    func testCopyingARichClipWritesRTFAndPlainFallback() throws {
        let board = NSPasteboard(name: .init("DroppyRichPaste-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: board)
        let rich = NSMutableAttributedString(string: "formatted", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
        let rtf = try rich.data(from: NSRange(location: 0, length: rich.length),
                                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let clip = ClipboardItem(type: .all, text: "formatted", richRTFBase64: rtf.base64EncodedString())
        service.addItem(clip)
        service.copyToClipboard(clip)
        XCTAssertEqual(board.string(forType: .string), "formatted")
        XCTAssertNotNil(board.data(forType: .rtf))
    }

    // MARK: - Importers

    func testMaccyAndRaycastParsersAndDedupe() {
        let maccy = #"{"items":[{"value":"first","type":"text"},{"value":"second"},{"value":"first"}]}"#
        let texts = ClipImporters.parseMaccy(Data(maccy.utf8))
        XCTAssertEqual(texts, ["first", "second", "first"])
        let clips = ClipImporters.items(from: texts, source: .maccy)
        XCTAssertEqual(clips.map(\.text), ["first", "second"])
        XCTAssertTrue(clips.allSatisfy { $0.detail == "Imported from Maccy" && $0.sourceBundleID == "com.p0deje.Maccy" })

        let raycast = #"[{"text":"alpha"},{"content":"beta"},{"text":"gamma"}]"#
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(raycast.utf8)), ["alpha", "beta", "gamma"])
        let csv = "text,createdAt\n\"hello, world\",2024-01-01\nplain,2024-01-02\n"
        XCTAssertEqual(ClipImporters.parseRaycastExport(Data(csv.utf8)), ["hello, world", "plain"])
        XCTAssertEqual(ClipImporters.parseRaycastRows([
            ["text": "one"], ["content": "two"], ["other": 1], ["text": ""],
        ]), ["one", "two"])
    }

    func testRaycastDatabaseUsesReadOnlyArgvAndParsedRows() throws {
        let database = FileManager.default.temporaryDirectory
            .appendingPathComponent("raycast-fixture-\(UUID().uuidString).sqlite")
        FileManager.default.createFile(atPath: database.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: database) }
        var seen: [[String]] = []
        let texts = ClipImporters.raycastDatabaseTexts(database: database) { arguments in
            seen.append(arguments)
            return [["text": "copied from db"], ["text": "copied from db"]]
        }
        XCTAssertEqual(texts, ["copied from db"])
        XCTAssertEqual(seen.count, 1)
        XCTAssertTrue(seen.first?.contains("-readonly") == true)
        XCTAssertTrue(seen.first?.contains("-json") == true)
        XCTAssertTrue(seen.first?.last?.hasPrefix("SELECT") == true)
    }

    func testRaycastDatabaseReadsInProcessSQLiteAndSurvivesCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("raycast-inproc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("raycast.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE clipboard_history (text TEXT);
        INSERT INTO clipboard_history (text) VALUES ('first clip'), ('second clip'), ('second clip');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        XCTAssertEqual(ClipImporters.raycastDatabaseTexts(database: dbURL), ["second clip", "first clip"])

        let corruptURL = dir.appendingPathComponent("corrupt.sqlite")
        try Data("not a sqlite db".utf8).write(to: corruptURL)
        XCTAssertEqual(ClipImporters.raycastDatabaseTexts(database: corruptURL), [])
    }

    // MARK: - Encryption

    func testEncryptionRoundTripTamperAndWrongKey() throws {
        let crypto = ClipboardEncryption(key: SymmetricKey(size: .bits256))
        let payload = Data("formatted clipboard payload".utf8)
        let cipher = try crypto.encrypt(payload)
        XCTAssertNotEqual(cipher, payload)
        XCTAssertEqual(try crypto.decrypt(cipher), payload)
        var tampered = cipher
        tampered[tampered.count - 1] ^= 0x01
        XCTAssertThrowsError(try crypto.decrypt(tampered))
        XCTAssertThrowsError(try ClipboardEncryption(key: SymmetricKey(size: .bits256)).decrypt(cipher))
    }

    func testEncryptionIsOptInAndMigratesBothWays() {
        let defaults = TestDefaults.make().defaults
        XCTAssertFalse(defaults.bool(forKey: ClipboardService.encryptionEnabledKey))
        let crypto = ClipboardEncryption(key: SymmetricKey(size: .bits256))
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard(), encryption: crypto)
        XCTAssertFalse(service.isEncryptionEnabled)
        service.addItem(ClipboardItem(type: .all, text: "migrate me"))
        XCTAssertNotNil(defaults.data(forKey: "droppy.clipboard.v1"))
        XCTAssertNil(defaults.data(forKey: "droppy.clipboard.v1.encrypted"))

        XCTAssertNil(service.setEncryptionEnabled(true))
        XCTAssertTrue(service.isEncryptionEnabled)
        XCTAssertNotNil(defaults.data(forKey: "droppy.clipboard.v1.encrypted"))
        XCTAssertNil(defaults.data(forKey: "droppy.clipboard.v1"))

        XCTAssertNil(service.setEncryptionEnabled(false))
        XCTAssertFalse(service.isEncryptionEnabled)
        XCTAssertNotNil(defaults.data(forKey: "droppy.clipboard.v1"))
        XCTAssertNil(defaults.data(forKey: "droppy.clipboard.v1.encrypted"))
    }


    func testCorruptPlaintextHistoryIsKeptAsideInsteadOfOverwritten() throws {
        let defaults = TestDefaults.make().defaults
        let corrupt = Data("{not valid clipboard json".utf8)
        defaults.set(corrupt, forKey: "droppy.clipboard.v1")

        let first = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertTrue(first.historyUnavailable)
        XCTAssertTrue(first.items.isEmpty)
        XCTAssertEqual(defaults.data(forKey: ClipboardService.corruptedStorageKey), corrupt)
        XCTAssertNil(defaults.data(forKey: "droppy.clipboard.v1"))

        first.addItem(ClipboardItem(type: .all, text: "new copy"))
        XCTAssertEqual(defaults.data(forKey: ClipboardService.corruptedStorageKey), corrupt)
        let saved = try XCTUnwrap(defaults.data(forKey: "droppy.clipboard.v1"))
        XCTAssertEqual(try JSONDecoder().decode([ClipboardItem].self, from: saved).map(\.text), ["new copy"])

        let second = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertFalse(second.historyUnavailable)
        XCTAssertEqual(second.items.map(\.text), ["new copy"])
        XCTAssertEqual(defaults.data(forKey: ClipboardService.corruptedStorageKey), corrupt)
    }

    func testLostKeyKeepsCiphertextAndShowsUnavailable() {
        let defaults = TestDefaults.make().defaults
        let key = SymmetricKey(size: .bits256)
        let first = ClipboardService(startMonitoring: false, defaults: defaults,
                                     pasteboard: TestDefaults.pasteboard(),
                                     encryption: ClipboardEncryption(key: key))
        XCTAssertNil(first.setEncryptionEnabled(true))
        first.addItem(ClipboardItem(type: .all, text: "kept but hidden"))
        let originalCipher = defaults.data(forKey: "droppy.clipboard.v1.encrypted")
        XCTAssertNotNil(originalCipher)

        let second = ClipboardService(startMonitoring: false, defaults: defaults,
                                      pasteboard: TestDefaults.pasteboard(),
                                      encryption: ClipboardEncryption(key: SymmetricKey(size: .bits256)))
        XCTAssertTrue(second.historyUnavailable)
        XCTAssertTrue(second.items.isEmpty)
        second.addItem(ClipboardItem(type: .all, text: "new copy while locked"))
        XCTAssertEqual(defaults.data(forKey: "droppy.clipboard.v1.encrypted"), originalCipher,
                       "saving while historyUnavailable must never overwrite ciphertext with a wrong key")
        XCTAssertNotNil(second.setEncryptionEnabled(true))
        XCTAssertEqual(defaults.data(forKey: "droppy.clipboard.v1.encrypted"), originalCipher)
        XCTAssertNotNil(second.setEncryptionEnabled(false))
        XCTAssertEqual(defaults.data(forKey: "droppy.clipboard.v1.encrypted"), originalCipher)

        // Once the key is available again, switching on recovers the saved
        // clips instead of overwriting the ciphertext with an empty history.
        let recovered = ClipboardService(startMonitoring: false, defaults: defaults,
                                         pasteboard: TestDefaults.pasteboard(),
                                         encryption: ClipboardEncryption(key: key))
        XCTAssertTrue(recovered.historyUnavailable)
        XCTAssertNil(recovered.setEncryptionEnabled(true))
        XCTAssertFalse(recovered.historyUnavailable)
        XCTAssertEqual(recovered.items.map(\.text), ["kept but hidden"])
        XCTAssertNotNil(defaults.data(forKey: "droppy.clipboard.v1.encrypted"))
    }

    func testBooleanSizeCapPreferenceFallsBackToDefault() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardService.sizeCapKey)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertEqual(service.sizeCapMB, ClipboardService.defaultSizeCapMB)
    }
}

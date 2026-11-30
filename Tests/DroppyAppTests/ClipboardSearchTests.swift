import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardSearchTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func makeFixture() throws -> (service: ClipboardService, defaults: UserDefaults, root: URL) {
        let folderName = "DroppyClipSearchTests-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard(),
                                       imagesDirectory: root.appendingPathComponent("ClipImages", isDirectory: true))
        return (service, defaults, root)
    }

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + offset)
    }

    private func record(_ items: [ClipboardItem], in service: ClipboardService) {
        for item in items { service.recordCapture(item) }
    }

    func testUnaccentedAndAccentedQueriesFindCopiedTitlesBothWays() throws {
        let (service, _, _) = try makeFixture()
        let accented = ClipboardItem(type: .all, text: "Relatório final", date: date(3))
        let plain = ClipboardItem(type: .all, text: "Relatorio mensal", date: date(2))
        let unrelated = ClipboardItem(type: .all, text: "Shopping list", date: date(1))
        record([unrelated, plain, accented], in: service)

        service.searchQuery = "relatorio"
        XCTAssertEqual(service.filteredItems.map(\.id), [accented.id, plain.id])

        service.searchQuery = "relatório"
        XCTAssertEqual(service.filteredItems.map(\.id), [accented.id, plain.id])
        XCTAssertFalse(service.filteredItems.contains { $0.id == unrelated.id })
    }

    func testAccentInsensitiveSearchChecksDetailTagAndEveryFilePath() throws {
        let (service, _, root) = try makeFixture()
        let detailed = ClipboardItem(type: .all, text: "money", detail: "Orçamento mensal", date: date(4))
        let tagged = ClipboardItem(type: .all, text: "drink", date: date(3), tag: "café")
        let firstPath = root.appendingPathComponent("alpha.txt").path
        let accentedPath = root.appendingPathComponent("Relatório final.pdf").path
        let groupedFile = ClipboardItem(type: .files, text: firstPath, date: date(2),
                                        filePaths: [firstPath, accentedPath])
        let unrelated = ClipboardItem(type: .all, text: "unrelated", detail: "plain", date: date(1), tag: "plain")
        record([unrelated, groupedFile, tagged, detailed], in: service)

        service.searchQuery = "orcamento"
        XCTAssertEqual(service.filteredItems.map(\.id), [detailed.id])

        service.searchQuery = "cafe"
        XCTAssertEqual(service.filteredItems.map(\.id), [tagged.id])

        service.searchQuery = "relatorio"
        XCTAssertEqual(service.filteredItems.map(\.id), [groupedFile.id],
                       "the second grouped path must be searched as its own field")
    }

    func testComposedAndDecomposedCafeMatchInTagsAndFilePaths() throws {
        let (service, _, root) = try makeFixture()
        let composedCafe = "caf\u{E9}"
        let decomposedCafe = "cafe\u{301}"
        let tagged = ClipboardItem(type: .all, text: "tag target", date: date(5), tag: decomposedCafe)
        let composedFile = ClipboardItem(type: .files,
                                         text: root.path + "/nfc-\(composedCafe).txt",
                                         date: date(4))
        let decomposedFile = ClipboardItem(type: .files,
                                           text: root.path + "/nfd-\(decomposedCafe).txt",
                                           date: date(3))
        let unrelated = ClipboardItem(type: .all, text: "tea", date: date(2), tag: "tea")
        record([unrelated, decomposedFile, composedFile, tagged], in: service)
        let expected = [tagged.id, composedFile.id, decomposedFile.id]

        for query in ["cafe", composedCafe, decomposedCafe] {
            service.searchQuery = query
            XCTAssertEqual(service.filteredItems.map(\.id), expected,
                           "query \(String(reflecting: query)) must match both Unicode representations")
        }
        XCTAssertFalse(service.filteredItems.contains { $0.id == unrelated.id })
    }

    func testTypeFilterStillExcludesMatchingWrongTypeAndUnrelatedItems() throws {
        let (service, _, root) = try makeFixture()
        let textReport = ClipboardItem(type: .all, text: "report notes", date: date(5))
        let textAccent = ClipboardItem(type: .all, text: "Relatório notes", date: date(4))
        let fileReport = ClipboardItem(type: .files,
                                       text: root.appendingPathComponent("report.pdf").path,
                                       date: date(3))
        let fileAccent = ClipboardItem(type: .files,
                                       text: root.appendingPathComponent("Relatório.pdf").path,
                                       date: date(2))
        let unrelatedFile = ClipboardItem(type: .files,
                                          text: root.appendingPathComponent("spreadsheet.csv").path,
                                          date: date(1))
        record([unrelatedFile, fileAccent, fileReport, textAccent, textReport], in: service)
        service.selectedFilter = .files

        service.searchQuery = "report"
        XCTAssertEqual(service.filteredItems.map(\.id), [fileReport.id])

        service.searchQuery = "relatorio"
        XCTAssertEqual(service.filteredItems.map(\.id), [fileAccent.id])
    }

    func testTrimmingSingleSubstringAndFieldBoundariesArePreserved() throws {
        let (service, _, _) = try makeFixture()
        let phrase = ClipboardItem(type: .all, text: "Relatório final", date: date(4))
        let reorderedWords = ClipboardItem(type: .all, text: "final draft and Relatório", date: date(3))
        let splitFields = ClipboardItem(type: .all, text: "rela", detail: "torio", date: date(2))
        let unrelated = ClipboardItem(type: .all, text: "unrelated", date: date(1))
        record([unrelated, splitFields, reorderedWords, phrase], in: service)

        service.searchQuery = "  relatorio final\n"
        XCTAssertEqual(service.filteredItems.map(\.id), [phrase.id],
                       "the words are one substring, not independent tokens")

        service.searchQuery = "relatorio"
        let matches = service.filteredItems.map(\.id)
        XCTAssertTrue(matches.contains(phrase.id))
        XCTAssertTrue(matches.contains(reorderedWords.id))
        XCTAssertFalse(matches.contains(splitFields.id),
                       "text plus detail must not join across the field boundary")
    }

    func testEmptyQueryKeepsPinStarOrderingAndTypeFilter() throws {
        let (service, defaults, root) = try makeFixture()
        let regularOld = ClipboardItem(type: .all, text: "regular old", date: date(1))
        let both = ClipboardItem(type: .all, text: "pinned favorite", date: date(2), isStarred: true, isPinned: true)
        let starred = ClipboardItem(type: .all, text: "starred", date: date(3), isStarred: true)
        let pinned = ClipboardItem(type: .all, text: "pinned", date: date(4), isPinned: true)
        let regularNew = ClipboardItem(type: .all, text: "regular new", date: date(5))
        let file = ClipboardItem(type: .files, text: root.appendingPathComponent("file.txt").path, date: date(6))
        record([regularOld, both, starred, pinned, regularNew, file], in: service)
        service.searchQuery = "  \n"

        XCTAssertEqual(service.filteredItems.map(\.id),
                       [both.id, pinned.id, starred.id, file.id, regularNew.id, regularOld.id])

        defaults.set("After favorites", forKey: "settings.clipboard.pinnedOrder")
        XCTAssertEqual(service.filteredItems.map(\.id),
                       [both.id, starred.id, pinned.id, file.id, regularNew.id, regularOld.id])

        service.selectedFilter = .files
        XCTAssertEqual(service.filteredItems.map(\.id), [file.id])
    }
}

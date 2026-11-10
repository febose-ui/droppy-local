import XCTest
@testable import DroppyApp

@MainActor
final class LocalFeaturesTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testAccountPersistsEditsAndDeletesOnlyItsIdentity() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set("keep", forKey: "islandNotes.v1")
        let account = LocalAccount(defaults: defaults)
        XCTAssertNil(account.profile)
        XCTAssertThrowsError(try account.save(name: "  "))
        try account.save(name: "  Alex  ")
        let id = try XCTUnwrap(account.profile?.id)
        try account.save(name: "Alex Smith")
        let restored = LocalAccount(defaults: defaults)
        XCTAssertEqual(restored.profile?.id, id)
        XCTAssertEqual(restored.profile?.name, "Alex Smith")
        restored.delete()
        XCTAssertNil(LocalAccount(defaults: defaults).profile)
        XCTAssertEqual(defaults.string(forKey: "islandNotes.v1"), "keep")
        try restored.save(name: "New account")
        XCTAssertNotEqual(restored.profile?.id, id)
    }

    private func package(id: String = "my-widget", link: String? = "https://example.com") -> LocalDroplet {
        LocalDroplet(version: 1, id: id, name: "My widget", author: "Test author",
                     rows: [.init(label: "Documentation", value: "Open docs", link: link)])
    }

    func testDropletInstallUpdateAndRemovalKeepOriginalFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.json")
        try JSONEncoder().encode(package()).write(to: original)
        let repository = LocalDropletRepository(folder: folder.appendingPathComponent("installed"))
        let item = try await repository.read(original)
        try await repository.install(item)
        var installed = try await repository.installed()
        XCTAssertEqual(installed, [item])
        let update = LocalDroplet(version: 1, id: item.id, name: "Updated", author: item.author, rows: item.rows)
        try await repository.install(update)
        installed = try await repository.installed()
        XCTAssertEqual(installed, [update])
        try await repository.remove(update)
        installed = try await repository.installed()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    func testDropletsRejectTraversalExecutableLinksAndOversizedPackages() throws {
        for id in ["../outside", "/tmp/a", "", "has.dot", "has space"] {
            XCTAssertThrowsError(try LocalDroplet.decode(JSONEncoder().encode(package(id: id))))
        }
        for link in ["file:///tmp/a", "javascript:alert(1)", "http://example.com", "https://user:pass@example.com", "https:relative"] {
            XCTAssertThrowsError(try LocalDroplet.decode(JSONEncoder().encode(package(link: link))))
        }
        XCTAssertThrowsError(try LocalDroplet.decode(Data(repeating: 32, count: 65_537)))
        let unknown = LocalDroplet(version: 2, id: "future", name: "Future", author: "Test", rows: package().rows)
        XCTAssertThrowsError(try LocalDroplet.decode(JSONEncoder().encode(unknown)))
    }

    func testDropletImportRejectsSymlinks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.json")
        let link = folder.appendingPathComponent("link.json")
        try JSONEncoder().encode(package()).write(to: original)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let repository = LocalDropletRepository(folder: folder.appendingPathComponent("installed"))
        do { _ = try await repository.read(link); XCTFail("Symbolic import should be rejected") }
        catch { XCTAssertTrue(FileManager.default.fileExists(atPath: original.path)) }
    }
}

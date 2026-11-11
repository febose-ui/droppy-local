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

}

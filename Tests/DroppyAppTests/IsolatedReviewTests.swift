import AppKit
import XCTest
@testable import DroppyApp

final class IsolatedReviewTests: XCTestCase {
    func testReviewRequiresADirectUUIDTemporaryDirectory() throws {
        let temporary = FileManager.default.temporaryDirectory
        let id = UUID()
        let root = temporary.appendingPathComponent("DroppyReview-\(id.uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = try IsolatedReviewConfiguration(root: root)
        XCTAssertEqual(config.id, id)
        XCTAssertEqual(config.preferencesDomain, root.resolvingSymlinksInPath().appendingPathComponent("Preferences").path)
        XCTAssertNotEqual(config.clipboardName, .general)
        XCTAssertNotEqual(config.dragName, .drag)
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: temporary))
        let nested = root.appendingPathComponent(root.lastPathComponent)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: nested))
        let link = temporary.appendingPathComponent("DroppyReview-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: link) }
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: link))
        try Data("{}".utf8).write(to: root.appendingPathComponent("Preferences.plist"))
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root), "reusing a seeded root must fail closed")
    }

    func testNormalRuntimeKeepsPreferenceIdentity() {
        XCTAssertFalse(AppRuntime.isIsolated)
        XCTAssertTrue(UserDefaults.droppy === UserDefaults.standard)
    }
}

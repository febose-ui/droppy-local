import XCTest
@testable import DroppyApp

final class PackagingTests: XCTestCase {
    func testInfoPlistIsARegularIconifiedApp() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp/Resources/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        XCTAssertEqual(plist?["CFBundleIconFile"] as? String, "Droppy.icns")
        XCTAssertEqual(plist?["LSUIElement"] as? Bool, false)
        XCTAssertEqual(plist?["CFBundleShortVersionString"] as? String, "1.1.0")
        XCTAssertEqual(plist?["CFBundleVersion"] as? String, "2")
    }

    func testGitignoreKeepsOfficialLocalIconOutOfGit() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".gitignore")
        let text = try String(contentsOf: url)
        XCTAssertTrue(text.contains("local-assets/"))
    }

    func testBundleScriptGeneratesFullIcnsWithFallback() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/bundle.sh")
        let text = try String(contentsOf: url)
        XCTAssertTrue(text.contains("droppy-official-1024.png"))
        XCTAssertTrue(text.contains("droppy-512.png"))
        XCTAssertTrue(text.contains("512x512@2x:1024"))
        XCTAssertTrue(text.contains("Droppy.icns"))
    }
}

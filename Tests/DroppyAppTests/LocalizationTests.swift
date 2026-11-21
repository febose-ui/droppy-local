import Foundation
import XCTest

/// The String Catalog is a shipped resource. These tests open the file from
/// the source tree (the test bundle does not re-bundle app resources) and check
/// that every key we claim to translate really has a human Portuguese value,
/// matching placeholders and the unchanged product name.
final class LocalizationTests: XCTestCase {
    private struct Catalog: Decodable {
        let sourceLanguage: String
        let strings: [String: Entry]
        let version: String
    }

    private struct Entry: Decodable {
        let localizations: [String: Localization]
    }

    private struct Localization: Decodable {
        let stringUnit: Unit
    }

    private struct Unit: Decodable {
        let state: String
        let value: String
    }

    private func loadCatalog() throws -> Catalog {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // DroppyAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("Sources/DroppyApp/Resources/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    func testCatalogHasEnglishSourceAndCurrentVersion() throws {
        let catalog = try loadCatalog()
        XCTAssertEqual(catalog.sourceLanguage, "en")
        XCTAssertEqual(catalog.version, "1")
        XCTAssertGreaterThan(catalog.strings.count, 40)
    }

    func testEveryKeyHasATranslatedPortugueseValue() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings {
            guard let pt = entry.localizations["pt"] else {
                return XCTFail("Missing Portuguese for key: \(key)")
            }
            XCTAssertEqual(pt.stringUnit.state, "translated", "key: \(key)")
            XCTAssertFalse(pt.stringUnit.value.isEmpty, "empty pt value for key: \(key)")
        }
    }

    func testPortugueseKeepsInterpolationPlaceholders() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings {
            let pt = entry.localizations["pt"]?.stringUnit.value ?? ""
            let enPlaceholders = key.components(separatedBy: "%").dropFirst().compactMap { $0.first }
            let ptPlaceholders = pt.components(separatedBy: "%").dropFirst().compactMap { $0.first }
            XCTAssertEqual(enPlaceholders, ptPlaceholders, "placeholder mismatch for key: \(key)")
        }
    }

    func testProductNameIsUnchanged() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings where key.contains("Droppy") {
            XCTAssertEqual(entry.localizations["pt"]?.stringUnit.value, key,
                           "the product name must not be translated: \(key)")
        }
    }
}

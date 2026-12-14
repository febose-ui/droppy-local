import Foundation
import XCTest
@testable import DroppyApp

/// The String Catalog is a shipped resource, resolved at runtime by `L10n`
/// (SwiftPM `.process` leaves it as raw JSON, so `String(localized:)` cannot
/// reach it). These tests open the file from the source tree and check that
/// every key has a human European-Portuguese (pt-PT) value, that placeholders
/// and the product name survive, and that no view hard-codes a user-facing
/// string literal outside the allow-list.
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

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // DroppyAppTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo root
    private static let catalogURL = repoRoot
        .appendingPathComponent("Sources/DroppyApp/Resources/Localizable.xcstrings")
    private static let sourcesURL = repoRoot.appendingPathComponent("Sources/DroppyApp")

    private func loadCatalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: Self.catalogURL))
    }

    /// Decode only the escapes this scanner treats as significant. The old
    /// implementation repeatedly searched and rebuilt the whole normalized
    /// source for every unicode escape; this one-pass version keeps the audit
    /// linear in the size of the source tree.
    private func decodeScannerEscapes(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        var index = raw.startIndex
        while index < raw.endIndex {
            if raw[index] == "\u{5C}" {
                let next = raw.index(after: index)
                if next < raw.endIndex, raw[next] == "n" {
                    result.append("\n")
                    index = raw.index(after: next)
                    continue
                }
                if next < raw.endIndex, raw[next] == "u" {
                    let brace = raw.index(after: next)
                    if brace < raw.endIndex, raw[brace] == "{" {
                        var close = raw.index(after: brace)
                        var digits = ""
                        while close < raw.endIndex, raw[close] != "}", digits.count < 8 {
                            digits.append(raw[close])
                            close = raw.index(after: close)
                        }
                        if close < raw.endIndex, raw[close] == "}",
                           let scalar = UInt32(digits, radix: 16),
                           let value = Unicode.Scalar(scalar) {
                            result.append(Character(value))
                            index = raw.index(after: close)
                            continue
                        }
                    }
                }
            }
            result.append(raw[index])
            index = raw.index(after: index)
        }
        return result
    }

    /// Extract ordinary one-line string literals with a small UTF-8 state
    /// machine. It intentionally matches the semantics of the former regex
    /// (`"((?:[^"\\]|\\.)*)"`) while avoiding regex-engine overhead across
    /// hundreds of Swift files; triple-quoted literals are not catalog keys.
    private func simpleStringLiterals(in source: String) -> [String] {
        let bytes = Array(source.utf8)
        var literals: [String] = []
        var index = 0
        while index < bytes.count {
            guard bytes[index] == 34 else {
                index += 1
                continue
            }
            var cursor = index + 1
            var content: [UInt8] = []
            var closed = false
            while cursor < bytes.count {
                if bytes[cursor] == 92, cursor + 1 < bytes.count {
                    content.append(bytes[cursor])
                    content.append(bytes[cursor + 1])
                    cursor += 2
                    continue
                }
                if bytes[cursor] == 34 {
                    literals.append(String(decoding: content, as: UTF8.self))
                    cursor += 1
                    closed = true
                    break
                }
                content.append(bytes[cursor])
                cursor += 1
            }
            index = closed ? cursor : bytes.count
        }
        return literals
    }

    /// Proper nouns and non-words that may stay as literals — one per line.
    private func allowList() throws -> Set<String> {
        let url = Self.repoRoot.appendingPathComponent("Tests/DroppyAppTests/localization-allowlist.txt")
        let text = try String(contentsOf: url, encoding: .utf8)
        return Set(text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }

    func testCatalogHasEnglishSourceAndCurrentVersion() throws {
        let catalog = try loadCatalog()
        XCTAssertEqual(catalog.sourceLanguage, "en")
        XCTAssertEqual(catalog.version, "1")
        XCTAssertGreaterThan(catalog.strings.count, 40)
    }

    func testEveryEnglishKeyHasAEuropeanPortugueseValue() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings {
            guard let pt = entry.localizations["pt-PT"] else {
                XCTFail("Missing pt-PT for key: \(key)")
                continue
            }
            XCTAssertEqual(pt.stringUnit.state, "translated", "key: \(key)")
            XCTAssertFalse(pt.stringUnit.value.isEmpty, "empty pt-PT value for key: \(key)")
        }
    }

    /// The locale is European Portuguese, never generic or Brazilian.
    func testCatalogUsesPtPTNotGenericPt() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings {
            XCTAssertNil(entry.localizations["pt"], "key uses pt, not pt-PT: \(key)")
            XCTAssertNil(entry.localizations["pt-BR"], "key uses pt-BR, not pt-PT: \(key)")
        }
    }

    func testPortugueseKeepsInterpolationPlaceholders() throws {
        let catalog = try loadCatalog()
        let token = try NSRegularExpression(pattern: "%[0-9]*\\$?[@dfu]", options: [])
        for (key, entry) in catalog.strings {
            guard let pt = entry.localizations["pt-PT"] else { continue }
            let enTokens = token.matches(in: key, range: NSRange(key.startIndex..., in: key))
                .compactMap { Range($0.range, in: key).map { String(key[$0]) } }.sorted()
            let ptValue = pt.stringUnit.value
            let ptTokens = token.matches(in: ptValue, range: NSRange(ptValue.startIndex..., in: ptValue))
                .compactMap { Range($0.range, in: ptValue).map { String(ptValue[$0]) } }.sorted()
            XCTAssertEqual(enTokens, ptTokens, "placeholder mismatch for key: \(key)")
        }
    }

    /// Proper nouns survive translation; "Droppy" appears in every pt-PT value
    /// whose English key names the product.
    func testProductNameSurvivesTranslation() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings where key.contains("Droppy") {
            guard let pt = entry.localizations["pt-PT"] else { continue }
            XCTAssertTrue(pt.stringUnit.value.contains("Droppy"), "product name dropped in: \(key)")
        }
    }

    func testEnglishCatalogEntriesAreSourceKeys() throws {
        let catalog = try loadCatalog()
        for (key, entry) in catalog.strings {
            if let english = entry.localizations["en"]?.stringUnit.value {
                XCTAssertEqual(english, key, "English source text must remain the catalog key for: \(key)")
            }
        }
    }

    /// Keys for copy present in neither main's winning UI nor relay's
    /// orthogonal surfaces must leave the catalogue too. The disabled Lock
    /// Screen design-preview rows are visible copy in main's UI, so their
    /// translations are live and deliberately are not listed here.
    func testRemovedFeatureKeysDoNotRemainInCatalog() throws {
        let catalog = try loadCatalog()
        for key in [
            "No timer service in this build",
            "Edit widgets",
            "Open the shelf at a chosen widget.",
        ] {
            XCTAssertNil(catalog.strings[key], "removed feature key still in catalogue: \(key)")
        }
    }

    func testEnglishLocaleFastPathCoversRegionalEnglish() {
        XCTAssertTrue(L10n.isEnglishLocale("en"))
        XCTAssertTrue(L10n.isEnglishLocale("en-US"))
        XCTAssertTrue(L10n.isEnglishLocale("en_GB"))
        XCTAssertFalse(L10n.isEnglishLocale("pt-PT"))
    }

    /// `L10n` resolves the shipped catalog: pt-PT value under override, English
    /// fallback on the key, never blank.
    func testResolverServesCatalogAndFallsBack() throws {
        let catalog = try loadCatalog()
        let someKey = try XCTUnwrap(catalog.strings.first(where: { $0.value.localizations["pt-PT"] != nil })?.key)
        let ptValue = catalog.strings[someKey]!.localizations["pt-PT"]!.stringUnit.value
        L10n.applyOverride("pt-PT")
        XCTAssertEqual(L10n.s(someKey), ptValue)
        XCTAssertEqual(L10n.s("a key that is not in the catalog"), "a key that is not in the catalog")
        L10n.applyOverride("en")
        XCTAssertEqual(L10n.s(someKey), someKey)
        L10n.applyOverride(nil)
    }

    /// The tray tile's pin/preview help and accessibility strings reached users
    /// as raw literals: the literal scanner's direct-call patterns miss a
    /// ternary or an interpolation, so pt-PT was silently absent on that pane.
    func testTrayTileAccessibilityStringsAreLocalized() throws {
        let catalog = try loadCatalog()
        let keys = ["Unpin · keep through retention", "Pin · keep through retention",
                    "Unpin %@", "Pin %@", "Preview %@", "Copy %lld files",
                    "Press Space for Quick Look. Drag to copy this file."]
        for key in keys {
            XCTAssertNotNil(catalog.strings[key], "missing catalog key: \(key)")
        }
        L10n.applyOverride("pt-PT")
        XCTAssertEqual(L10n.f("Copy %lld files", 3), "Copiar 3 ficheiros")
        XCTAssertEqual(L10n.f("Pin %@", "notes.txt"), "Fixar notes.txt")
        L10n.applyOverride(nil)
    }

    /// Language codes normalize to the shipped "pt-PT".
    func testLocaleNormalization() {
        XCTAssertEqual(L10n.normalize("pt"), "pt-PT")
        XCTAssertEqual(L10n.normalize("pt_PT"), "pt-PT")
        XCTAssertEqual(L10n.normalize("en"), "en")
        XCTAssertNil(L10n.normalize(nil))
        XCTAssertNil(L10n.normalize(""))
    }

    /// `L10n.s` deliberately bypasses the literal scanner, so a new key can be
    /// added to a view without ever reaching the catalog. In pt-PT that renders
    /// the English key verbatim — catch it here instead.
    func testEveryL10nLiteralHasACatalogEntry() throws {
        let catalog = try loadCatalog()
        let pattern = try NSRegularExpression(pattern: #"L10n\.(?:s|text|f)\(\s*"((?:[^"\\]|\\.)*)""#, options: [])
        var missing: [String] = []
        let enumerator = FileManager.default.enumerator(at: Self.sourcesURL, includingPropertiesForKeys: nil)!
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                // Swift escapes are the same key as their runtime characters in
                // the catalog: \u{00B7} is · and \n is a real newline.
                var key = String(text[range])
                key = key.replacingOccurrences(of: "\\n", with: "\n")
                key = key.replacingOccurrences(of: "\\u{", with: "§")
                while let start = key.range(of: "§"),
                      let end = key.range(of: "}", range: start.upperBound..<key.endIndex),
                      let scalar = UInt32(key[key.index(after: start.lowerBound)..<end.lowerBound], radix: 16),
                      let scalarValue = Unicode.Scalar(scalar) {
                    key.replaceSubrange(start.lowerBound..<end.upperBound, with: String(Character(scalarValue)))
                }
                guard !key.isEmpty else { continue } // the opening quote of a multiline literal
                if catalog.strings[key] == nil { missing.append("\(file.lastPathComponent): \(key)") }
            }
        }
        XCTAssertTrue(missing.isEmpty, "L10n keys absent from the catalog:\n" + missing.sorted().joined(separator: "\n"))
    }

    /// The catalog is shipped in the app bundle, so stale translations cost
    /// size and make removed features look wired. Keys may contain Unicode
    /// escapes in Swift source; decode each string literal once rather than
    /// searching the whole source tree again for every one of the catalog's
    /// thousands of keys.
    func testCatalogHasNoUnusedKeys() throws {
        let catalog = try loadCatalog()
        var literals = Set<String>()
        var normalizedSource = ""
        let enumerator = FileManager.default.enumerator(at: Self.sourcesURL, includingPropertiesForKeys: nil)!
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            normalizedSource += source + "\n"
            for literal in simpleStringLiterals(in: source) {
                literals.insert(decodeScannerEscapes(literal))
            }
        }
        normalizedSource = decodeScannerEscapes(normalizedSource)
        // Most keys are complete literals. The few deliberately composed or
        // plural-selected keys are escaped into one alternating regex, so the
        // source tree is scanned once rather than once per residual key.
        let residual = catalog.strings.keys.filter { !literals.contains($0) }
        var foundIndirect = Set<String>()
        if !residual.isEmpty {
            let pattern = residual.map(NSRegularExpression.escapedPattern(for:)).sorted { $0.count > $1.count }.joined(separator: "|")
            let indirectPattern = try NSRegularExpression(pattern: pattern)
            for match in indirectPattern.matches(in: normalizedSource, range: NSRange(normalizedSource.startIndex..., in: normalizedSource)) {
                if let range = Range(match.range, in: normalizedSource) { foundIndirect.insert(String(normalizedSource[range])) }
            }
        }
        let unused = residual.filter { !foundIndirect.contains($0) }
        XCTAssertTrue(unused.isEmpty, "unused catalog keys:\n" + unused.sorted().joined(separator: "\n"))
    }

    /// The system-language choice resolves pt-BR to the shipped pt-PT catalog,
    /// and an explicit app choice still wins over both language lists.
    func testSystemLanguageFallsBackToPortugueseCatalog() {
        XCTAssertEqual(L10n.resolveLocale(override: nil, stored: nil, preferred: ["pt-BR", "en"]), "pt-PT")
        XCTAssertEqual(L10n.resolveLocale(override: nil, stored: ["en", "pt-PT"], preferred: ["pt-PT"]), "en")
        XCTAssertEqual(L10n.resolveLocale(override: "en", stored: ["pt-PT"], preferred: ["pt-PT"]), "en")
        XCTAssertEqual(L10n.resolveLocale(override: nil, stored: nil, preferred: []), "en")
    }

    @MainActor
    func testSettingsTitlesAndSearchFollowTheChosenLanguage() throws {
        let catalog = try loadCatalog()
        let general = try XCTUnwrap(catalog.strings["General"]?.localizations["pt-PT"]?.stringUnit.value)
        let shelf = try XCTUnwrap(catalog.strings["Shelf"]?.localizations["pt-PT"]?.stringUnit.value)
        L10n.applyOverride("pt-PT")
        defer { L10n.applyOverride(nil) }
        XCTAssertEqual(SettingsRoute.general.localizedTitle, general)
        XCTAssertEqual(SettingsRoute.shelf.localizedTitle, shelf)
        let model = SettingsModel()
        model.search = general.lowercased()
        XCTAssertTrue(model.matches(.general))
        XCTAssertFalse(model.matches(.basket))
    }

    /// A view must not hard-code a user-facing string literal. Matches literals
    /// passed as the first argument of a visible control, or to `title:`,
    /// `help:`, `subtitle:`, `prompt:`, `messageText`, notification
    /// `title`/`body`, and the common display modifiers. Allow-listed proper
    /// nouns and letter-free symbols (like "⌘" or "%") are exempt; the
    /// deliberate bypass is `Text(verbatim:)` / `L10n.s`.
    func testNoHardCodedUserFacingLiteralsInViews() throws {
        let allowed = try allowList()
        let patterns = [
            #"\b(Text|Label|Button|Toggle|Menu|Picker|CapsText|CapsLabel|SSection|SRow|SCheck|SMenu|SMenuRow|SLinkRow|SButtonRow|SToast|TextField|SecureField|ProgressView|IslandNavItem|MenuItem|SStat|SPageHeader|SBadgeRow|SNote)\s*\(\s*"([^"\\]+)""#,
            #"(title|help|subtitle|prompt|messageText|informativeText|placeholder|header):\s*"([^"\\]+)""#,
            #"\.(navigationTitle|accessibilityLabel|help|badge|accessibilityHint|accessibilityValue)\s*\(\s*"([^"\\]+)"#,
        ]
        let regexes = try patterns.map { try NSRegularExpression(pattern: $0) }
        var violations: [String] = []
        let enumerator = FileManager.default.enumerator(at: Self.sourcesURL, includingPropertiesForKeys: nil)!
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            // L10n is the resolver itself; snapshot fixtures are never seen by users.
            if file.lastPathComponent == "L10n.swift" { continue }
            if file.lastPathComponent.hasPrefix("SnapshotRenderer") { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for regex in regexes {
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range(at: 2), in: text) else { continue }
                    let literal = String(text[range])
                    if allowed.contains(literal) { continue }
                    if !literal.contains(where: { $0.isLetter }) { continue }
                    violations.append("\(file.lastPathComponent): \"\(literal)\"")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
            "hard-coded user-facing literals (route through L10n or add to localization-allowlist.txt):\n"
            + violations.sorted().joined(separator: "\n"))
    }
}

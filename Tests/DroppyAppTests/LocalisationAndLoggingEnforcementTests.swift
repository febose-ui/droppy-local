import XCTest
@testable import DroppyApp

/// Source-scanning enforcement for two regressions that are invisible in
/// compiled behaviour: user-facing prose hard-coded in views instead of going
/// through L10n, and service error logging that bypasses SecretRedactor.
/// Both scans encode the allowances proven in the relay4 audit: numeric or
/// symbolic interpolations are data, not prose, and DroppyLog is itself the
/// redaction boundary.
final class LocalisationAndLoggingEnforcementTests: XCTestCase {

    private func projectRoot(file: StaticString = #filePath) -> URL {
        var directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        return directory
    }

    private func swiftFiles(under subdirectory: String) throws -> [(path: String, source: String)] {
        let root = projectRoot().appendingPathComponent(subdirectory)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            result.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8)))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    /// `Text("literal")`/`Label("literal", ...)` containing Latin letters is
    /// user-facing prose and must go through L10n — anywhere in the app, not
    /// just in Views/: the relay found hard-coded release notes in
    /// Services/WhatsNewCenter and error copy in Windows/FilePreviewWindow,
    /// both invisible to a Views-only scan. Pure interpolations (`\(count)`),
    /// punctuation and symbols are data presentation, not prose.
    /// SnapshotRenderer files are excluded: their strings are fixture content
    /// for review captures, deliberately not localized.
    func testViewsDoNotHardcodeUserFacingProse() throws {
        var violations: [String] = []
        let pattern = try NSRegularExpression(pattern: #"(?:Text|Label)\("([^"\\]{2,})""#)
        let errorPattern = try NSRegularExpression(pattern: #"errorDescription: String\? \{ "([^"\\]{2,})""#)
        for (path, source) in try swiftFiles(under: "Sources/DroppyApp") {
            if path.hasPrefix("Design/SnapshotRenderer") || path == "Design/SnapshotRenderer.swift" { continue }
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                guard !line.contains("L10n") else { continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                for match in pattern.matches(in: line, range: range) + errorPattern.matches(in: line, range: range) {
                    guard let literalRange = Range(match.range(at: 1), in: line) else { continue }
                    let literal = String(line[literalRange])
                    // Language-neutral acronyms and format names (CSV, JSON)
                    // are data, not prose: they are identical in every locale.
                    let isAcronym = literal == literal.uppercased() && literal.count <= 5
                    if literal.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil && !isAcronym {
                        violations.append("\(path):\(index + 1) hard-coded prose \(literal) — route through L10n")
                    }
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    /// Services log errors through DroppyLog, which is the single boundary
    /// applying SecretRedactor. A raw `os.Logger` or print of an error object
    /// in a service can leak paths, account names or tokens into unified log.
    func testServiceErrorLoggingGoesThroughTheRedactionBoundary() throws {
        var violations: [String] = []
        let directLogger = try NSRegularExpression(pattern: #"Logger\(subsystem|os\.log|NSLog\(|print\(.*error"#)
        for (path, source) in try swiftFiles(under: "Sources/DroppyApp/Services") {
            if path.hasSuffix("DroppyLog.swift") || path.hasSuffix("SecretRedactor.swift") { continue }
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                if directLogger.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)) != nil {
                    violations.append("\(path):\(index + 1) raw error logging bypasses DroppyLog/SecretRedactor: \(trimmed)")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    /// The boundary itself must keep redacting: a string carrying a token or
    /// secret shape never reaches the log message unchanged.
    func testDroppyLogRedactsSecretShapes() {
        let tokenish = "sk-ant-api03-AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVv"
        let redacted = SecretRedactor.redact("failed with \(tokenish) at /Users/ops")
        XCTAssertFalse(redacted.contains(tokenish), "token shape must be redacted")
    }
}

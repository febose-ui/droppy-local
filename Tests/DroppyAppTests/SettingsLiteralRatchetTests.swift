import XCTest

final class SettingsLiteralRatchetTests: XCTestCase {
    private struct Hit: Hashable {
        let category: String
        let path: String
        let line: Int
        let text: String

        var key: String { "\(category)|\(path)|\(text)" }
    }

    func testSettingsLiteralAllowlistOnlyShrinksAndHasNoStaleEntries() throws {
        let root = try repositoryRoot()
        let hits = try scanSettingsHits(root: root)
        let hitKeys = Set(hits.map(\.key))
        let entries = try allowlistEntries(root: root)
        var failures: [String] = []

        for entry in entries {
            let serial = Int(entry.id) ?? .max
            if serial < 1 || serial > 4 {
                failures.append("allowlist serial \(entry.id) exceeds the ratchet ceiling 0004; remove entries instead of adding new ones")
            }
            if !hitKeys.contains("\(entry.category)|\(entry.path)|\(entry.text)") {
                failures.append("stale allowlist entry \(entry.id): \(entry.category)|\(entry.path)|\(entry.text)")
            }
        }

        let allowed = Set(entries.map { "\($0.category)|\($0.path)|\($0.text)" })
        for hit in hits where !allowed.contains(hit.key) {
            failures.append("unallowlisted \(hit.category) literal at \(hit.path):\(hit.line): \(hit.text)")
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private struct AllowlistEntry {
        let id: String
        let category: String
        let path: String
        let text: String
    }

    private func allowlistEntries(root: URL) throws -> [AllowlistEntry] {
        let url = root.appendingPathComponent("Tests/DroppyAppTests/SettingsLiteralAllowlist.txt")
        return try String(contentsOf: url, encoding: .utf8)
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line in
                let parts = line.components(separatedBy: "|")
                XCTAssertEqual(parts.count, 4, "malformed allowlist line: \(line)")
                return AllowlistEntry(id: parts[0], category: parts[1], path: parts[2], text: parts[3])
            }
    }

    private func scanSettingsHits(root: URL) throws -> [Hit] {
        let settings = root.appendingPathComponent("Sources/DroppyApp/Views/Settings")
        var files = try FileManager.default.contentsOfDirectory(at: settings, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        files.append(root.appendingPathComponent("Sources/DroppyApp/Windows/SettingsWindow.swift"))
        let radius = try NSRegularExpression(pattern: #"(?:cornerRadius\s*:\s*|\.cornerRadius\(\s*)\d+(?:\.\d+)?"#)
        let opacity = try NSRegularExpression(pattern: #"\.opacity\(\s*0?\.\d+"#)
        var hits: [Hit] = []
        for file in files.sorted(by: { $0.path < $1.path }) {
            let relative = file.path.replacingOccurrences(of: root.path + "/", with: "")
            let source = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let range = NSRange(line.startIndex..., in: line)
                if line.contains(".font(.system(size:") || line.contains("Font.system(size:") {
                    hits.append(Hit(category: "font", path: relative, line: index + 1, text: trimmed))
                }
                if radius.firstMatch(in: line, range: range) != nil {
                    hits.append(Hit(category: "radius", path: relative, line: index + 1, text: trimmed))
                }
                if opacity.firstMatch(in: line, range: range) != nil {
                    hits.append(Hit(category: "opacity", path: relative, line: index + 1, text: trimmed))
                }
            }
        }
        return hits
    }

    private func repositoryRoot(file: StaticString = #filePath) throws -> URL {
        var directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        guard directory.path != "/" else { throw XCTSkip("Package.swift not found above test source") }
        return directory
    }
}

import XCTest
@testable import DroppyApp

/// Small affordances inside the narrow island must still be clickable without
/// pixel-hunting. Visual glyph sizes can stay small, but primary row actions
/// need a real hit frame and hidden hover controls must not intercept clicks.
final class HitTargetTests: XCTestCase {
    private func source(_ relative: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                let fileName = candidate.deletingPathExtension().lastPathComponent
                let siblings = ((try? FileManager.default.contentsOfDirectory(at: candidate.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix(fileName + "+") && $0.pathExtension == "swift" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                return try ([candidate] + siblings).map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTFail("missing \(relative)", file: file, line: line)
        return ""
    }

    func testPrimaryRowTogglesHaveRealHitFrames() throws {
        let notes = try source("Sources/DroppyApp/Views/NoteRow.swift")
        let homework = try source("Sources/DroppyApp/Views/IslandHomeworkView.swift")
        XCTAssertTrue(notes.contains(".frame(width: 28, height: 28)"),
                      "note completion/star controls need a 28 pt hit frame")
        XCTAssertTrue(homework.contains(".frame(width: 28, height: 28)"),
                      "homework completion needs a 28 pt hit frame")
        XCTAssertTrue(notes.contains(".contentShape(Rectangle())"))
        XCTAssertTrue(homework.contains(".contentShape(Rectangle())"))
    }

    func testMusicSecondaryControlsDoNotRequirePixelHunting() throws {
        // The Music page (pass 23) replaced the old panel's 28 pt circles with
        // 38 x 32 transport buttons and 34 x 32 queue / output buttons.
        let music = try source("Sources/DroppyApp/Views/Shelf/ShelfMusicPage.swift")
        XCTAssertTrue(music.contains(".frame(width: 38, height: 32)"), "previous/play/next must be at least 28 pt")
        XCTAssertTrue(music.contains(".frame(width: 34, height: 32)"), "queue and output buttons must be at least 28 pt")
        XCTAssertFalse(music.contains(".frame(width: 22, height: 22)"), "a 22 pt control frame must not return")
        XCTAssertTrue(music.contains(".frame(height: 18)"), "the scrubber needs an 18 pt hit target")
    }

    func testInvisibleNoteMenuDoesNotInterceptClicksOrVoiceOver() throws {
        let notes = try source("Sources/DroppyApp/Views/NoteRow.swift")
        guard let range = notes.range(of: "            menu\n") else {
            XCTFail("note row menu placement missing")
            return
        }
        let tail = String(notes[range.lowerBound...].prefix(260))
        XCTAssertTrue(tail.contains(".allowsHitTesting(showsControls)"),
                      "a zero-opacity menu still receives clicks unless hit testing is disabled")
        XCTAssertTrue(tail.contains(".accessibilityHidden(!showsControls)"),
                      "invisible controls must also leave the accessibility tree")
    }
}

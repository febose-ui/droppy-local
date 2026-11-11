import XCTest
@testable import DroppyApp

/// "Show the island on": every display, the main one, or one by name.
final class IslandDisplaysTests: XCTestCase {
    private let screens = [IslandDisplays.Candidate(name: "Built-in Retina Display", isMain: false),
                           IslandDisplays.Candidate(name: "LG UltraFine", isMain: true)]

    func testEveryMainOrNamedDisplay() {
        XCTAssertEqual(IslandDisplays.pick(screens, choice: IslandDisplays.every), [0, 1])
        XCTAssertEqual(IslandDisplays.pick(screens, choice: ""), [0, 1], "unset means every display")
        XCTAssertEqual(IslandDisplays.pick(screens, choice: IslandDisplays.main), [1])
        XCTAssertEqual(IslandDisplays.pick(screens, choice: "Built-in Retina Display"), [0])
    }

    func testAMissingDisplayFallsBackToMainSoTheIslandNeverVanishes() {
        XCTAssertEqual(IslandDisplays.pick(screens, choice: "Studio Display"), [1])
        XCTAssertEqual(IslandDisplays.pick([IslandDisplays.Candidate(name: "Only", isMain: false)], choice: IslandDisplays.main), [0])
        XCTAssertEqual(IslandDisplays.pick([], choice: IslandDisplays.every), [])
    }
}

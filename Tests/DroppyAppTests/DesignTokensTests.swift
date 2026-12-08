import XCTest
@testable import DroppyApp

final class DesignTokensTests: XCTestCase {
    func testSpacingScaleIsOneOrderedEvenRhythm() {
        let scale = [
            DroppyUI.Space.xxs,
            DroppyUI.Space.xs,
            DroppyUI.Space.s,
            DroppyUI.Space.sm,
            DroppyUI.Space.m,
            DroppyUI.Space.ml,
            DroppyUI.Space.l,
            DroppyUI.Space.xl,
            DroppyUI.Space.xxl,
        ]
        XCTAssertEqual(scale, [2, 4, 6, 8, 10, 12, 14, 20, 24])
        XCTAssertEqual(scale, scale.sorted())
        XCTAssertEqual(Set(scale).count, scale.count)
    }

    func testTypeScaleIsOrderedAndKeepsReadableFloor() {
        XCTAssertEqual(DroppyUI.TextSize.caption, 9.5)
        XCTAssertEqual(DroppyUI.TextSize.body, 11)
        XCTAssertEqual(DroppyUI.TextSize.emphasis, 12.5)
        XCTAssertEqual(DroppyUI.TextSize.title, 15)
        XCTAssertLessThan(DroppyUI.TextSize.caption, DroppyUI.TextSize.body)
        XCTAssertLessThan(DroppyUI.TextSize.body, DroppyUI.TextSize.emphasis)
        XCTAssertLessThan(DroppyUI.TextSize.emphasis, DroppyUI.TextSize.title)
    }

    func testSharedRadiiStayOnTheContinuousCornerScale() {
        XCTAssertEqual(DroppyUI.rSmall, 10)
        XCTAssertEqual(DroppyUI.rTile, 14)
        XCTAssertEqual(DroppyUI.rCard, 18)
        XCTAssertEqual(DroppyUI.rWindow, 20)
        XCTAssertEqual(DroppyUI.rPanel, 22)
        XCTAssertLessThan(DroppyUI.rSmall, DroppyUI.rTile)
        XCTAssertLessThan(DroppyUI.rTile, DroppyUI.rCard)
        XCTAssertLessThan(DroppyUI.rCard, DroppyUI.rWindow)
        XCTAssertLessThan(DroppyUI.rWindow, DroppyUI.rPanel)
    }
}

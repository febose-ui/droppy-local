import Foundation
import XCTest
@testable import DroppyApp

/// Pure layout rules and the one-time migration for the editable Home grid.
/// No UI or live services here; the tile views keep their own poll tests.
final class HomeLayoutTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Defaults

    func testDefaultLayoutIsTheLegacyGrid() {
        let layout = HomeWidgetLayout.default
        XCTAssertEqual(layout.placed, [.schedule, .homework, .agents, .notes, .clips, .mac])
        XCTAssertEqual(layout.pages.count, 2)
        XCTAssertEqual(layout.pages[0].count, 4)
        XCTAssertEqual(layout.pages[1].count, 2)
        XCTAssertTrue(layout.favorites.isEmpty)
        XCTAssertTrue(layout.isValid)
    }

    func testNoPageExceedsTheCap() {
        XCTAssertEqual(HomeWidgetLayout.maximumWidgetsPerPage, 4)
        XCTAssertTrue(HomeWidgetLayout.default.pages.allSatisfy {
            $0.count <= HomeWidgetLayout.maximumWidgetsPerPage
        })
    }

    // MARK: - Edits

    func testAddingAnAlreadyPlacedWidgetIsRejected() {
        XCTAssertFalse(HomeWidgetLayout.default.canAdd(.schedule))
        XCTAssertNil(HomeWidgetLayout.default.adding(.schedule, toPage: 0))
        XCTAssertNil(HomeWidgetLayout.default.adding(.mac, toPage: 9))
    }

    func testRemovingEveryWidgetThenAddingRefillsPages() {
        var layout = HomeWidgetLayout.default
        for widget in HomeWidget.allCases {
            layout = layout.removing(widget) ?? layout
        }
        XCTAssertTrue(layout.placed.isEmpty)
        // With the widgets gone, all six can be added again without duplicates.
        for widget in HomeWidget.allCases {
            layout = layout.adding(widget, toPage: 0) ?? layout
        }
        XCTAssertEqual(Set(layout.placed), Set(HomeWidget.allCases))
        XCTAssertTrue(layout.isValid)
        XCTAssertTrue(layout.pages.allSatisfy { $0.count <= HomeWidgetLayout.maximumWidgetsPerPage })
    }

    func testFullPageSpillsToANewPage() {
        let onePage = HomeWidgetLayout(pages: [[.schedule, .homework, .agents, .notes]], favorites: [])
        let added = onePage.adding(.clips, toPage: 0)
        XCTAssertNotNil(added)
        XCTAssertEqual(added?.pages.count, 2)
        XCTAssertEqual(added?.pages[1], [.clips])
        XCTAssertTrue(added?.isValid ?? false)
    }

    func testMoveWithinAndAcrossPages() {
        let layout = HomeWidgetLayout.default
        let samePage = layout.moving(fromPage: 0, fromIndex: 0, toPage: 0, toIndex: 2)
        XCTAssertEqual(samePage?.pages[0], [.homework, .agents, .schedule, .notes])

        let crossPage = layout.moving(fromPage: 0, fromIndex: 3, toPage: 1, toIndex: 1)
        XCTAssertEqual(crossPage?.pages[0], [.schedule, .homework, .agents])
        XCTAssertEqual(crossPage?.pages[1], [.clips, .notes, .mac])
        XCTAssertTrue(crossPage?.isValid ?? false)

        // Out-of-range moves are ignored rather than corrupting the layout.
        XCTAssertNil(layout.moving(fromPage: 4, fromIndex: 0, toPage: 0, toIndex: 0))
        XCTAssertNil(layout.moving(fromPage: 0, fromIndex: 9, toPage: 0, toIndex: 0))
        XCTAssertNil(layout.moving(fromPage: 0, fromIndex: 0, toPage: 9, toIndex: 0))
        // A no-op move still returns a valid, unchanged layout.
        let same = layout.moving(fromPage: 0, fromIndex: 0, toPage: 0, toIndex: 0)
        XCTAssertEqual(same, layout)
    }

    func testFavoriteToggleAndRemovalStaysValid() {
        let layout = HomeWidgetLayout.default
        let starred = layout.togglingFavorite(.notes)
        XCTAssertEqual(starred?.favorites, [.notes])
        XCTAssertTrue(starred?.isValid ?? false)

        let unstarred = starred?.togglingFavorite(.notes)
        XCTAssertTrue(unstarred?.favorites.isEmpty ?? false)

        let removed = starred?.removing(.notes)
        XCTAssertNil(removed?.position(of: .notes))
        XCTAssertFalse(removed?.favorites.contains(.notes) ?? true)
        XCTAssertTrue(removed?.isValid ?? false)
    }

    func testInvalidLayoutsAreRejected() {
        let duplicate = HomeWidgetLayout(pages: [[.schedule, .schedule]], favorites: [])
        XCTAssertFalse(duplicate.isValid)
        let overfull = HomeWidgetLayout(pages: [[.schedule, .homework, .agents, .notes, .clips]], favorites: [])
        XCTAssertFalse(overfull.isValid)
        let dangling = HomeWidgetLayout(pages: [[.schedule]], favorites: [.notes])
        XCTAssertFalse(dangling.isValid)
        let empty = HomeWidgetLayout(pages: [], favorites: [])
        XCTAssertFalse(empty.isValid)
    }

    // MARK: - Persistence and migration

    func testStoreRoundTripsALayout() {
        let (_, defaults) = TestDefaults.make()
        let store = HomeLayoutStore(defaults: defaults)
        let edited = HomeWidgetLayout.default
            .togglingFavorite(.agents)!
            .moving(fromPage: 0, fromIndex: 0, toPage: 1, toIndex: 0)!
        store.save(edited)

        let reloaded = HomeLayoutStore(defaults: defaults).load()
        XCTAssertEqual(reloaded, edited)
    }

    func testMigrationWritesDefaultOnceAndDoesNotOverwrite() {
        let (_, defaults) = TestDefaults.make()
        let store = HomeLayoutStore(defaults: defaults)

        XCTAssertEqual(store.load(), .default)
        XCTAssertTrue(defaults.bool(forKey: HomeLayoutStore.migratedKey))
        XCTAssertNotNil(defaults.data(forKey: HomeLayoutStore.layoutKey))

        // An owner edit survives a later load; migration never runs twice.
        let edited = HomeWidgetLayout.default.togglingFavorite(.clips)!
        store.save(edited)
        XCTAssertEqual(HomeLayoutStore(defaults: defaults).load(), edited)

        defaults.removeObject(forKey: HomeLayoutStore.layoutKey)
        XCTAssertEqual(HomeLayoutStore(defaults: defaults).load(), .default)
        XCTAssertNil(defaults.data(forKey: HomeLayoutStore.layoutKey),
                     "a cleared layout must not silently resurrect the default")
    }

    func testCorruptSavedLayoutFallsBackToDefault() {
        let (_, defaults) = TestDefaults.make()
        defaults.set(Data("not json".utf8), forKey: HomeLayoutStore.layoutKey)
        defaults.set(true, forKey: HomeLayoutStore.migratedKey)
        XCTAssertEqual(HomeLayoutStore(defaults: defaults).load(), .default)
    }
}

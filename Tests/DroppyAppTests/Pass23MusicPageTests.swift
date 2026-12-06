import XCTest
@testable import DroppyApp

/// Home is gone and Music is the island's one music page: the pager, the
/// links that used to point at Home or the second Music tab, and the page's
/// own name all say so.
final class Pass23MusicPageTests: XCTestCase {
    func testThereIsNoHomeTabAndMusicIsTheShelfPage() {
        XCTAssertNil(NotchHUDView.Tab(rawValue: "home"))
        XCTAssertEqual(ShelfPage.allCases, [.nowPlaying])
        XCTAssertEqual(ShelfPage.nowPlaying.symbol, "music.note")
        XCTAssertEqual(ShelfPage.nowPlaying.caption, L10n.s("Music"))
        XCTAssertEqual(ShelfPage.nowPlaying.title, L10n.s("Now Playing"))
    }

    func testOldHomeAndMusicLinksOpenTheMusicPage() {
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=home"), .success(.openPage(tab: "shelf")))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=music"), .success(.openPage(tab: "shelf")))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=shelf"), .success(.openPage(tab: "shelf")))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=agents"), .success(.openPage(tab: "agents")))
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/page?tab=nope"), .failure(.invalidTab))
    }

    /// Every tab a link may name must be one the island can open, or one that
    /// is rewritten to one: no alias may point at a tab that doesn't exist.
    func testEveryAllowedTabResolvesToARealTab() {
        for name in DroppyURLRouter.allowedTabs {
            let resolved = DroppyURLRouter.tabAliases[name] ?? name
            XCTAssertNotNil(NotchHUDView.Tab(rawValue: resolved), "\(name) resolves to \(resolved)")
        }
    }

    func testScrubberFractionStaysOnTheBarWhateverTheDragDoes() {
        XCTAssertEqual(MusicScrub.fraction(x: 0, width: 200), 0)
        XCTAssertEqual(MusicScrub.fraction(x: 50, width: 200), 0.25)
        XCTAssertEqual(MusicScrub.fraction(x: 200, width: 200), 1)
        XCTAssertEqual(MusicScrub.fraction(x: -40, width: 200), 0, "dragging off the left end stays at the start")
        XCTAssertEqual(MusicScrub.fraction(x: 900, width: 200), 1, "dragging past the right end stays at the end")
        XCTAssertEqual(MusicScrub.fraction(x: 10, width: 0), 0, "a bar with no width never divides by zero")
        XCTAssertEqual(MusicScrub.fraction(x: .nan, width: 200), 0)
        XCTAssertEqual(MusicScrub.fraction(x: .infinity, width: 200), 0)
    }

    func testMusicIntegrationsOpenTheMusicPage() {
        for name in ["Apple Music Integration", "Spotify Integration"] {
            let item = DropletItem(name: name, blurb: "", symbol: "music.note", colors: [], author: .droppy, kind: .media, installs: 0)
            XCTAssertEqual(item.availability, .page(.shelf), "\(name) opens the Music page")
        }
    }
}

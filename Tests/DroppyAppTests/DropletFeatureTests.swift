import XCTest
@testable import DroppyApp

/// The six requested droplets are honest about what this build can do. These
/// cover the routing and the pure parsers/aggregators behind their sheets.
final class DropletFeatureTests: XCTestCase {
    func testSixStoreNamesRouteToADetailSheet() {
        for name in ["AI Stats", "Stocks & Crypto", "Audio Control", "Thaw", "DockDoor", "LocalSend"] {
            let detail = DropletDetail.forStoreName(name)
            XCTAssertNotNil(detail, name)
            XCTAssertEqual(detail?.title, name)
            XCTAssertEqual(DropletItem(name: name, blurb: "", symbol: "", colors: [], author: .droppy,
                                        kind: .utility, installs: 0).availability, .detail(detail!))
        }
        XCTAssertNil(DropletDetail.forStoreName("Lyrics"))
        let lyrics = DropletItem(name: "Lyrics", blurb: "", symbol: "", colors: [], author: .droppy,
                                 kind: .media, installs: 0).availability
        if case .toggle(let key, _) = lyrics {
            XCTAssertEqual(key, LyricsService.enabledKey)
        } else {
            XCTFail("Lyrics should still be a real install toggle")
        }
    }

    func testEveryDetailExplainsItselfAndMarksWorkingControls() {
        for detail in DropletDetail.allCases {
            XCTAssertFalse(detail.summary.isEmpty, "\(detail) needs an honest summary")
            XCTAssertFalse(detail.title.isEmpty)
        }
        XCTAssertTrue(DropletDetail.aiStats.hasWorkingControl)
        XCTAssertTrue(DropletDetail.markets.hasWorkingControl)
        XCTAssertFalse(DropletDetail.dockDoor.hasWorkingControl)
        XCTAssertFalse(DropletDetail.localSend.hasWorkingControl)
    }

    func testAIStatsTotalsHandleUnmeasuredHandsOnTime() {
        let laps = [
            AgentStatsLap(agentSeconds: 600, handsOnSeconds: 120, stepIns: 2, commits: 1),
            AgentStatsLap(agentSeconds: 300, handsOnSeconds: nil, stepIns: 1, commits: 0),
        ]
        let summary = AgentStatsSummary.from(laps)
        XCTAssertEqual(summary.agentMinutes, 15)
        XCTAssertEqual(summary.stepIns, 3)
        XCTAssertEqual(summary.commits, 1)
        XCTAssertEqual(summary.sessions, 2)
        // One unmeasured lap means hands-on is partial, not zero.
        XCTAssertEqual(summary.handsOnMinutes, 2)
        XCTAssertEqual(AgentStatsSummary.from([]), .empty)
        let unmeasured = AgentStatsSummary.from([laps[1]])
        XCTAssertNil(unmeasured.handsOnMinutes)
        XCTAssertEqual(unmeasured.handsOnText, "\u{2014}")
        XCTAssertNil(unmeasured.leverage)
    }

    func testAIStatsMergesLoggedSessionsWithHookedLapsWithoutDoubleCounting() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func lap(_ id: String, kind: AgentKind, seconds: Double, handsOn: Double?, stepIns: Int, commits: [String], source: Lap.Source) -> Lap {
            Lap(id: id, kind: kind, repoPath: "/r/shop", task: id, startedAt: start, endedAt: start.addingTimeInterval(seconds),
                agentSeconds: seconds, handsOnSeconds: handsOn, stepIns: stepIns, commits: commits,
                filesModified: 0, steps: [], source: source)
        }
        let hooked = lap("abc", kind: .claude, seconds: 600, handsOn: 120, stepIns: 2, commits: ["1a2b3c4"], source: .hook)
        let sameSessionFromItsLog = lap("claude-abc", kind: .claude, seconds: 600, handsOn: nil, stepIns: 0, commits: ["1a2b3c4"], source: .log)
        let unhooked = lap("codex-x", kind: .codex, seconds: 300, handsOn: nil, stepIns: 1, commits: ["5e6f7a8"], source: .log)

        let summary = AgentStatsSummary.from(hook: [hooked], log: [sameSessionFromItsLog, unhooked])

        XCTAssertEqual(summary.sessions, 2, "the logged copy of a hooked session must not count twice")
        XCTAssertEqual(summary.agentMinutes, 15)
        XCTAssertEqual(summary.stepIns, 3)
        XCTAssertEqual(summary.commits, 2)
        XCTAssertEqual(summary.handsOnMinutes, 2)
    }

    func testMarketParsersReadPublicShapesAndRejectGarbage() {
        let stocks = #"{"chart":{"result":[{"meta":{"symbol":"NVDA","regularMarketPrice":120.0,"chartPreviousClose":100.0}}]}}"#
        let quote = MarketParser.stock(Data(stocks.utf8))
        XCTAssertEqual(quote.count, 1)
        XCTAssertEqual(quote.first?.symbol, "NVDA")
        XCTAssertEqual(quote.first?.price, 120)
        XCTAssertEqual(quote.first?.changePercent ?? 0, 20, accuracy: 0.001)

        let crypto = #"{"bitcoin":{"usd":65000,"usd_24h_change":2.5},"ethereum":{"usd":3000}}"#
        let coins = MarketParser.crypto(Data(crypto.utf8))
        XCTAssertEqual(coins.map(\.symbol), ["BTC", "ETH"])
        XCTAssertEqual(coins.first?.changePercent ?? 0, 2.5, accuracy: 0.001)
        XCTAssertNil(coins.last?.changePercent)

        XCTAssertTrue(MarketParser.stock(Data("not json".utf8)).isEmpty)
        XCTAssertTrue(MarketParser.crypto(Data("{}".utf8)).isEmpty)
        XCTAssertEqual(MarketSymbols.stocks, ["NVDA", "GOOGL"])
        XCTAssertTrue(MarketSymbols.stockURL("NVDA")?.absoluteString.contains("NVDA") == true)
        XCTAssertTrue(MarketSymbols.cryptoURL?.absoluteString.contains("coingecko") == true)
    }

    func testWindowListFiltersToNamedOnScreenWindows() {
        let raw: [[String: Any]] = [
            [kCGWindowLayer as String: 0, kCGWindowNumber as String: 10,
             kCGWindowOwnerName as String: "Finder", kCGWindowName as String: "Downloads"],
            [kCGWindowLayer as String: 1, kCGWindowNumber as String: 11,
             kCGWindowOwnerName as String: "Dock", kCGWindowName as String: "ignored"],
            [kCGWindowLayer as String: 0, kCGWindowNumber as String: 12,
             kCGWindowOwnerName as String: "Safari", kCGWindowName as String: ""],
        ]
        let windows = WindowList.entries(from: raw)
        XCTAssertEqual(windows.map(\.owner), ["Finder"])
        XCTAssertEqual(windows.first?.title, "Downloads")
        XCTAssertTrue(WindowList.entries(from: nil).isEmpty)
    }
}

import XCTest
@testable import DroppyApp

@MainActor
final class MarketLifecycleTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testDisableClearsLoadingAndRejectsLateResultsWithoutMoreRequests() async {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: MarketService.enabledKey)
        let loader = SuspendedQuoteLoader()
        let service = MarketService(defaults: defaults, load: { await loader.read($0) })
        let fetch = Task { await service.fetch() }
        while await loader.count == 0 { await Task.yield() }
        XCTAssertTrue(service.isFetching)
        defaults.set(false, forKey: MarketService.enabledKey)
        service.settingsChanged()
        XCTAssertFalse(service.isFetching)
        await loader.finish()
        await fetch.value
        XCTAssertTrue(service.quotes.isEmpty)
        let count = await loader.count
        XCTAssertEqual(count, 1)
    }

    func testPartialResponseIsReportedIncludingMissingCrypto() async {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: MarketService.enabledKey)
        let service = MarketService(defaults: defaults, load: { url in
            if url.host == "api.coingecko.com" { return nil }
            return Data(#"{"chart":{"result":[{"meta":{"symbol":"NVDA","regularMarketPrice":10}}]}}"#.utf8)
        })
        await service.fetch()
        XCTAssertFalse(service.quotes.isEmpty)
        XCTAssertEqual(service.errorMessage, "Some quotes could not be loaded.")
        XCTAssertFalse(service.isFetching)
    }

    func testBooleanAndOverflowPricesAreRejected() {
        let boolean = #"{"bitcoin":{"usd":true},"ethereum":{"usd":2}}"#
        XCTAssertEqual(MarketParser.crypto(Data(boolean.utf8)).map(\.symbol), ["ETH"])
        let overflow = #"{"bitcoin":{"usd":1e400}}"#
        XCTAssertTrue(MarketParser.crypto(Data(overflow.utf8)).isEmpty)
    }
}

private actor SuspendedQuoteLoader {
    private(set) var count = 0
    private var continuation: CheckedContinuation<Data?, Never>?
    func read(_ url: URL) async -> Data? {
        count += 1
        return await withCheckedContinuation { continuation = $0 }
    }
    func finish() { continuation?.resume(returning: nil); continuation = nil }
}

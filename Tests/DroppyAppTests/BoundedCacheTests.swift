import XCTest
@testable import DroppyApp

final class BoundedCacheTests: XCTestCase {
    func testOldestDistinctEntryIsEvictedAtLimitPlusOne() {
        var cache = BoundedCache<String, Int>(maximumEntries: 3)
        cache.insert(1, forKey: "one")
        cache.insert(2, forKey: "two")
        cache.insert(3, forKey: "three")
        cache.insert(4, forKey: "four")
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache["one"])
        XCTAssertEqual(cache["two"], 2)
        XCTAssertEqual(cache["four"], 4)
        XCTAssertEqual(Set(cache.keys), Set(["two", "three", "four"]))
    }

    func testOverwriteDoesNotCreateASecondEntryOrEvictItself() {
        var cache = BoundedCache<String, Int>(maximumEntries: 2)
        cache.insert(1, forKey: "one")
        cache.insert(2, forKey: "two")
        cache.insert(20, forKey: "two")
        cache.insert(3, forKey: "three")
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache["one"])
        XCTAssertEqual(cache["two"], 20)
        XCTAssertEqual(cache["three"], 3)
    }
}

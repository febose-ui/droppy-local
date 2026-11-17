import Foundation
import XCTest
@testable import DroppyApp

/// Regression coverage for the Droplet detail sheets' main-thread reads. The
/// system calls themselves (Core Audio, CGWindowList) need a live desktop, so
/// these tests inject a suspended, synchronous loader into the same helper the
/// sheets use and verify the two properties that matter: the blocking work is
/// off the main actor, and a result from a superseded load is never published.
final class HangFixesTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testSynchronousLoaderRunsOffMainAndKeepsMainResponsive() async {
        let entered = SignalBox()
        let release = SignalBox()
        defer { release.signal() } // never strand the detached worker on a failure
        let sawMain = FlagBox()

        let loader = OffMainValueLoader(load: { () -> Int in
            sawMain.value = Thread.isMainThread
            entered.signal()
            release.wait()
            return 7
        })

        let ticket = loader.loadFresh()
        let pending = Task { await loader.resolved(ticket) }

        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success, "loader never started")
        XCTAssertFalse(sawMain.value, "the blocking loader must not run on the main actor")

        // A main-actor hop must still complete while the loader is suspended.
        // The timeout task keeps this from hanging if main ever is blocked.
        let mainIsFree = await withTaskGroup(of: Bool.self) { group in
            group.addTask { @MainActor in true }
            group.addTask {
                try? await Task.sleep(nanoseconds: 500_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        XCTAssertTrue(mainIsFree, "the main thread was blocked by the loader")

        release.signal()
        let value = await pending.value
        XCTAssertEqual(value, 7)
    }

    func testLateResultIsDiscardedWhenANewerLoadStarts() async {
        let firstStarted = SignalBox()
        let releaseFirst = SignalBox()
        defer { releaseFirst.signal() }
        let calls = CounterBox()

        let loader = OffMainValueLoader(load: { () -> Int in
            if calls.next() == 1 {
                firstStarted.signal()
                releaseFirst.wait()
                return 1
            }
            return 2
        })

        let firstTicket = loader.loadFresh()
        let first = Task { await loader.resolved(firstTicket) }
        XCTAssertEqual(firstStarted.wait(timeout: .now() + 5), .success)

        // A newer load supersedes the first one while it is still in flight.
        let secondTicket = loader.loadFresh()
        let second = await loader.resolved(secondTicket)
        XCTAssertEqual(second, 2)

        releaseFirst.signal()
        let stale = await first.value
        XCTAssertNil(stale, "a result from a superseded load must not be published")
    }

    func testPerformAndReloadRunsItsSideEffectOffMain() async {
        let sideEffectOnMain = FlagBox()
        let loader = OffMainValueLoader(load: { () -> Int in 99 })

        let value = await loader.performAndReload {
            sideEffectOnMain.value = Thread.isMainThread
        }

        XCTAssertEqual(value, 99)
        XCTAssertFalse(sideEffectOnMain.value, "the output-device switch must be off main")
    }
}

/// Mutable storage captured by `@Sendable` closures. Every access in these
/// tests is from a single worker or synchronized with a lock.
private final class SignalBox: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    func wait() { semaphore.wait() }
    func wait(timeout: DispatchTime) -> DispatchTimeoutResult { semaphore.wait(timeout: timeout) }
    func signal() { semaphore.signal() }
}

private final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); defer { lock.unlock() }; flag = newValue }
    }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}

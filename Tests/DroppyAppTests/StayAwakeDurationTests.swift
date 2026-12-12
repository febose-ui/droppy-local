import XCTest
@testable import DroppyApp

final class StayAwakeDurationTests: XCTestCase {
    func testDurationsIncludeIndefiniteAndUsefulWorkSessions() {
        XCTAssertEqual(StayAwakeDuration.allCases.map(\.minutes), [0, 15, 30, 60, 120, 240])
        XCTAssertEqual(StayAwakeDuration(minutes: 60), .oneHour)
        XCTAssertEqual(StayAwakeDuration(minutes: 999), .indefinite)
        XCTAssertEqual(StayAwakeDuration.indefinite.title, "Indefinitely")
    }

    @MainActor
    func testStorePersistsStayAwakeDuration() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        store.stayAwakeDurationMinutes = 30
        XCTAssertEqual(defaults.integer(forKey: "stayAwakeDurationMinutes"), 30)
        XCTAssertEqual(DroppyStore(defaults: defaults).stayAwakeDurationMinutes, 30)
        store.stayAwakeEnabled = false
    }
    @MainActor
    func testTimedSessionPersistsAbsoluteEndAndExpiredSessionTurnsOff() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let end = Date().addingTimeInterval(600)
        defaults.set(true, forKey: "stayAwakeEnabled")
        defaults.set(30, forKey: "stayAwakeDurationMinutes")
        defaults.set(end, forKey: "stayAwakeEndsAt")

        let store = DroppyStore(defaults: defaults)
        XCTAssertEqual(store.stayAwakeEndsAt, end)
        XCTAssertEqual(AwakeService.shared.endsAt, end)
        store.stayAwakeEnabled = false

        let expiredName = "\(name).expired"
        let expiredDefaults = UserDefaults(suiteName: expiredName)!
        defer { expiredDefaults.removePersistentDomain(forName: expiredName) }
        expiredDefaults.set(true, forKey: "stayAwakeEnabled")
        expiredDefaults.set(30, forKey: "stayAwakeDurationMinutes")
        expiredDefaults.set(Date().addingTimeInterval(-1), forKey: "stayAwakeEndsAt")
        let expiredStore = DroppyStore(defaults: expiredDefaults)
        XCTAssertFalse(expiredStore.stayAwakeEnabled)
        XCTAssertFalse(expiredDefaults.bool(forKey: "stayAwakeEnabled"))
        XCTAssertNil(expiredDefaults.object(forKey: "stayAwakeEndsAt"))
    }

    @MainActor
    func testAwakeTimersRegisterOnceWithDistinctProbeLabels() {
        let registry = RuntimeTimerRegistry(enabled: true)
        let service = AwakeService(timerRegistry: registry)
        service.setActive(true, endsAt: Date().addingTimeInterval(60))
        service.setLidClosedActive(true, minimumBattery: 0)
        defer {
            service.setLidClosedActive(false)
            service.setActive(false)
        }

        let snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.total, 2)
        XCTAssertEqual(snapshot.labels["timer.awake.end"], 1)
        XCTAssertEqual(snapshot.labels["timer.awake.lid-safety"], 1)
        XCTAssertNil(snapshot.labels["timer.awake.power-source"])
    }

    @MainActor
    func testAutomaticExpiryTurnsOffOwningStorePreference() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        AwakeService.shared.setActive(false)
        AwakeService.shared.setActive(true, endsAt: Date().addingTimeInterval(0.05))
        store.stayAwakeEnabled = true
        AwakeService.shared.setActive(true, endsAt: Date().addingTimeInterval(0.05))
        let deadline = Date().addingTimeInterval(1)
        while store.stayAwakeEnabled && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(AwakeService.shared.isActive)
        XCTAssertFalse(store.stayAwakeEnabled)
    }
}

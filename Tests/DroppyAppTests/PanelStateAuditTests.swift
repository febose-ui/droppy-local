import CryptoKit
import XCTest
@testable import DroppyApp

@MainActor
final class PanelStateAuditTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testHomeworkUsesScheduleLoadingAndPermissionStates() {
        XCTAssertEqual(ScheduleLoadState(accessDenied: false, isLoading: true, hasLoadedRange: true), .loading)
        XCTAssertEqual(ScheduleLoadState(accessDenied: true, isLoading: false, hasLoadedRange: true), .permissionDenied)
        XCTAssertEqual(ScheduleLoadState(accessDenied: false, isLoading: false, hasLoadedRange: true), .ready)
    }

    func testEncryptedHistoryRecoveryRetryReloadsWithoutOverwritingCiphertext() throws {
        let (_, defaults) = TestDefaults.make()
        let key = SymmetricKey(size: .bits256)
        let crypto = ClipboardEncryption(key: key)
        let wrong = ClipboardEncryption(key: SymmetricKey(size: .bits256))
        let item = ClipboardItem(type: .all, text: "recovered")
        let plain = try JSONEncoder().encode([item])
        defaults.set(try wrong.encrypt(plain), forKey: "droppy.clipboard.v1.encrypted")
        defaults.set(true, forKey: ClipboardEncryption.enabledKey)

        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard(), encryption: crypto)
        XCTAssertTrue(service.historyUnavailable)
        XCTAssertTrue(service.items.isEmpty)
        XCTAssertNotNil(defaults.data(forKey: "droppy.clipboard.v1.encrypted"))

        defaults.set(try crypto.encrypt(plain), forKey: "droppy.clipboard.v1.encrypted")
        service.reloadHistory()
        XCTAssertFalse(service.historyUnavailable)
        XCTAssertEqual(service.items.map(\.text), ["recovered"])
    }

    func testAgentInitialScanIsReportedOnlyAfterFirstApply() {
        let monitor = AgentMonitor(defaults: TestDefaults.make().defaults)
        XCTAssertFalse(monitor.hasCompletedInitialScan)
        monitor.apply([], announce: false)
        XCTAssertTrue(monitor.hasCompletedInitialScan)
    }

    func testTextEditingChangesNotifyThePanelInteractionDeadline() {
        let island = IslandState()
        var notifications = 0
        island.interactionDidChange = { notifications += 1 }

        island.isEditingText = true
        island.isEditingText = false

        XCTAssertEqual(notifications, 2)
    }
}

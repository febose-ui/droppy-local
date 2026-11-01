import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac and its display awake on demand by creating a power assertion.
/// Cleanly releases assertions on deinit or app termination.
@MainActor
final class AwakeService: ObservableObject {
    static let shared = AwakeService()

    @Published private(set) var isActive: Bool = false
    private var assertionID: IOPMAssertionID = 0

    init() {}

    deinit {
        let id = assertionID
        if id != 0 {
            IOPMAssertionRelease(id)
        }
    }

    /// Toggles the awake assertion state.
    @discardableResult
    func toggle() -> Bool {
        setActive(!isActive)
        return isActive
    }

    /// Sets the awake assertion state.
    func setActive(_ active: Bool) {
        if active {
            guard !isActive else { return }
            let reason = "Droppy Stay Awake" as CFString
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &assertionID
            )
            if result == kIOReturnSuccess {
                isActive = true
            }
        } else {
            guard isActive else { return }
            releaseAssertion()
            isActive = false
        }
    }

    private func releaseAssertion() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }
}

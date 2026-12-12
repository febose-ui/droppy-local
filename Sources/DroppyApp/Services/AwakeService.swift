import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac and its display awake on demand by creating a power assertion.
/// Cleanly releases assertions on deinit or app termination.
@MainActor
final class AwakeService: ObservableObject {
    static let shared = AwakeService()

    @Published private(set) var isActive: Bool = false
    @Published private(set) var endsAt: Date?
    /// Bumps once for every timed session that reaches its own end. Owners
    /// subscribe instead of replacing one shared callback.
    @Published private(set) var automaticExpiryCount = 0
    /// Separate lid-closed assertion: unlike ordinary Stay Awake, this tries
    /// to keep the system itself awake and is battery-limited.
    @Published private(set) var isLidClosedActive: Bool = false
    @Published private(set) var lidAutoOffReason: String?
    private var assertionID: IOPMAssertionID = 0
    private var lidAssertionID: IOPMAssertionID = 0
    private var expiryTimer: Timer?
    private var lidSafetyTimer: Timer?
    private let timerRegistry: RuntimeTimerRegistry

    init(timerRegistry: RuntimeTimerRegistry = .shared) {
        self.timerRegistry = timerRegistry
    }

    deinit {
        let id = assertionID
        if id != 0 { IOPMAssertionRelease(id) }
        let lidID = lidAssertionID
        if lidID != 0 { IOPMAssertionRelease(lidID) }
    }

    /// Toggles the awake assertion state.
    @discardableResult
    func toggle() -> Bool {
        setActive(!isActive)
        return isActive
    }

    /// Sets the awake assertion state. Timed sessions receive an absolute end
    /// date from their owner, so an app restart resumes the remaining time
    /// instead of silently starting a fresh full-length session.
    func setActive(_ active: Bool, endsAt endDate: Date? = nil) {
        if active {
            if let endDate, endDate <= Date() {
                if isActive { setActive(false) }
                return
            }
            if !isActive {
                let reason = "Droppy Stay Awake" as CFString
                let result = IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    reason,
                    &assertionID
                )
                guard result == kIOReturnSuccess else { return }
                isActive = true
            }
            expiryTimer?.invalidate()
            expiryTimer = nil
            endsAt = endDate
            if let endDate {
                let timer = Timer(fire: endDate, interval: 0, repeats: false) { [weak self] _ in
                    Task { @MainActor in self?.expireSession() }
                }
                timer.tolerance = 5
                RunLoop.main.add(timer, forMode: .common)
                timerRegistry.track(timer, label: "timer.awake.end")
                expiryTimer = timer
            }
        } else {
            guard isActive else { return }
            expiryTimer?.invalidate()
            expiryTimer = nil
            endsAt = nil
            releaseAssertion()
            isActive = false
        }
    }

    private func expireSession() {
        guard isActive else { return }
        expiryTimer?.invalidate()
        expiryTimer = nil
        endsAt = nil
        releaseAssertion()
        isActive = false
        automaticExpiryCount += 1
    }

    /// Safe clamshell mode. The first line of defence is a battery floor;
    /// there is no public macOS temperature API suitable for a hard thermal
    /// cut-off, so the UI documents that physical validation stays with the owner.
    func setLidClosedActive(_ active: Bool, minimumBattery: Int = 25) {
        if active {
            guard !isLidClosedActive else { return }
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Droppy lid-closed Stay Awake" as CFString,
                &lidAssertionID
            )
            guard result == kIOReturnSuccess else { return }
            isLidClosedActive = true
            lidAutoOffReason = nil
            let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkLidSafety(minimumBattery: minimumBattery) }
            }
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
            timerRegistry.track(timer, label: "timer.awake.lid-safety")
            lidSafetyTimer = timer
            checkLidSafety(minimumBattery: minimumBattery)
        } else {
            guard isLidClosedActive else { return }
            lidSafetyTimer?.invalidate()
            lidSafetyTimer = nil
            if lidAssertionID != 0 {
                IOPMAssertionRelease(lidAssertionID)
                lidAssertionID = 0
            }
            isLidClosedActive = false
        }
    }

    private func checkLidSafety(minimumBattery: Int) {
        let battery = SystemStatsService.shared.battery
        guard LidAwakeSafety.shouldAutoDisable(level: battery.level, hasBattery: battery.hasBattery,
                                               isCharging: battery.isCharging, minimumBattery: minimumBattery) else { return }
        lidAutoOffReason = L10n.f("Battery below %lld%%", minimumBattery)
        setLidClosedActive(false)
    }

    private func releaseAssertion() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }
}

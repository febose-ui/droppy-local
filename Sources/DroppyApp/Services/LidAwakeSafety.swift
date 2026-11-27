import Foundation

/// Pure safety rule for lid-closed stay-awake.
enum LidAwakeSafety {
    static func shouldAutoDisable(level: Int, hasBattery: Bool, isCharging: Bool, minimumBattery: Int) -> Bool {
        hasBattery && !isCharging && level >= 0 && level < minimumBattery
    }

    static func indicatorText(active: Bool, autoOffReason: String?) -> String {
        if active { return L10n.s("Lid-closed awake on") }
        if let autoOffReason { return L10n.f("Auto-off · %@", autoOffReason) }
        return L10n.s("Lid-closed awake off")
    }
}

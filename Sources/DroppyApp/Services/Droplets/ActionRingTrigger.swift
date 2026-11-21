import Carbon.HIToolbox
import Foundation

/// The Action Ring's hold chord: press ⌃⌥R and the ring opens under the
/// pointer, release and the hovered action runs. Releasing over the centre
/// (or past every item) dismisses without acting.
///
/// The ring itself never registers this directly — `show()`/`hide()` stay
/// callable from anywhere — so a review run with the droplet off pays nothing.
@MainActor
final class ActionRingTrigger {
    static let shared = ActionRingTrigger()

    /// Hold-to-open chord. ⌃⌥ keeps it clear of per-app ⌘ shortcuts.
    static let holdChord = KeyCombo(keyCode: kVK_ANSI_R, modifiers: controlKey | optionKey)

    private var token: UInt32?
    private(set) var isArmed = false

    func refresh() {
        let wanted = ActionRingService.shared.isEnabled && DropletTriggerGate.registrationAllowed
        guard wanted != isArmed else { return }
        if wanted {
            isArmed = true
            token = DropletHotKeyCenter.shared.register(
                keyCode: Self.holdChord.keyCode,
                modifiers: Self.holdChord.modifiers,
                onPress: { ActionRingService.shared.show() },
                onRelease: { ActionRingOverlay.shared.finish() })
            if token == nil { isArmed = false }
        } else {
            stop()
        }
    }

    func stop() {
        isArmed = false
        if let token { DropletHotKeyCenter.shared.unregister(token) }
        token = nil
    }
}

import Carbon.HIToolbox
import Foundation

/// Global shortcuts for Window Snap: ⌃⌥← snaps left, ⌃⌥→ snaps right, ⌃⌥↩
/// fills the screen. Registration happens through `DropletHotKeyCenter` (no
/// Accessibility needed for the hot key itself); `snap` still refuses without
/// the Accessibility grant, which is only asked for on enable.
///
/// A global edge-drag monitor can't see other apps' drags without extra
/// entitlements, so edge snapping stays honest in the UI — these shortcuts are
/// the production trigger.
@MainActor
final class WindowSnapTrigger {
    static let shared = WindowSnapTrigger()

    /// Chord → snap action. Pure table so tests can verify the bindings
    /// without registering real hot keys.
    static let regionChords: [(combo: KeyCombo, region: SnapRegion)] = [
        (KeyCombo(keyCode: kVK_LeftArrow, modifiers: controlKey | optionKey), .left),
        (KeyCombo(keyCode: kVK_RightArrow, modifiers: controlKey | optionKey), .right),
    ]
    static let maximizeChord = KeyCombo(keyCode: kVK_Return, modifiers: controlKey | optionKey)

    private var tokens: [UInt32] = []
    /// Chords macOS refused (usually owned by another app). Purely diagnostic.
    private(set) var refused: [String] = []
    private var isArmed = false

    /// Arms or disarms to match the droplet's enable switch. Called on
    /// lifecycle changes and by `DropletSurfaceWiring`'s defaults observer.
    func refresh() {
        let wanted = WindowSnapDropletService.shared.isEnabled && DropletTriggerGate.registrationAllowed
        guard wanted != isArmed else { return }
        wanted ? arm() : disarm()
    }

    func stop() { disarm() }

    private func arm() {
        isArmed = true
        refused = []
        let keys = DropletHotKeyCenter.shared
        for entry in Self.regionChords {
            let token = keys.register(keyCode: entry.combo.keyCode, modifiers: entry.combo.modifiers) {
                WindowSnapDropletService.shared.snap(entry.region)
            }
            if let token { tokens.append(token) } else { refused.append(entry.combo.display) }
        }
        let token = keys.register(keyCode: Self.maximizeChord.keyCode, modifiers: Self.maximizeChord.modifiers) {
            WindowSnapDropletService.shared.maximize()
        }
        if let token { tokens.append(token) } else { refused.append(Self.maximizeChord.display) }
        if tokens.isEmpty { isArmed = false }
    }

    private func disarm() {
        isArmed = false
        let keys = DropletHotKeyCenter.shared
        tokens.forEach { keys.unregister($0) }
        tokens = []
    }
}

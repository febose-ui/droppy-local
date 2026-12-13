import Carbon.HIToolbox
import Foundation

/// Carbon hot-key registration shared by the droplet triggers.
///
/// Droplets need key-up as well as key-down — Voice Transcribe is
/// push-to-talk and the Action Ring closes when its hold chord is released —
/// so each binding keeps a press and a release callback.
///
/// This is the droplets' own center on purpose: `HotKeyCenter` hands out
/// 1-based ids under the shared "DRPY" signature and every installed handler
/// receives every "DRPY" event, so a second instance would cross-fire.
/// `LauncherHotKeyCenter` solved that with its own signature; this center
/// uses "DRPD" and token-based unregister so several triggers can share it.
@MainActor
final class DropletHotKeyCenter {
    static let shared = DropletHotKeyCenter()

    private let signature: OSType = 0x4452_5044 // "DRPD"
    private var bindings: [UInt32: Binding] = [:]
    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private var nextID: UInt32 = 5_000

    private struct Binding {
        let press: () -> Void
        let release: () -> Void
    }

    /// Carbon accepts 7-bit key codes and non-negative modifier masks. This
    /// validation stays pure so invalid caller input is testable without
    /// registering a real global hot key.
    nonisolated static func isValidCombination(keyCode: Int, modifiers: Int) -> Bool {
        (0...127).contains(keyCode) && modifiers >= 0
    }

    /// Registers a chord; returns its token, or nil when macOS refuses it
    /// (usually because another app already owns the chord).
    @discardableResult
    func register(
        keyCode: Int,
        modifiers: Int,
        onPress: @escaping () -> Void,
        onRelease: @escaping () -> Void = {}
    ) -> UInt32? {
        guard Self.isValidCombination(keyCode: keyCode, modifiers: modifiers),
              let code = UInt32(exactly: keyCode),
              let flags = UInt32(exactly: modifiers) else { return nil }
        installHandlerIfNeeded()
        let id = nextID
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            code,
            flags,
            EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return nil }
        nextID += 1
        hotKeys[id] = ref
        bindings[id] = Binding(press: onPress, release: onRelease)
        return id
    }

    /// Removes one registered chord. Unknown tokens are ignored.
    func unregister(_ token: UInt32) {
        if let ref = hotKeys.removeValue(forKey: token) {
            UnregisterEventHotKey(ref)
        }
        bindings.removeValue(forKey: token)
    }

    func unregisterAll() {
        hotKeys.values.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        bindings.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
        nextID = 5_000
    }

    /// Runs the callback for one Carbon event on the main actor (where
    /// `bindings` lives). Unknown ids are ignored.
    private func fire(_ id: UInt32, isRelease: Bool) {
        guard let binding = bindings[id] else { return }
        if isRelease { binding.release() } else { binding.press() }
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let center = Unmanaged<DropletHotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            guard hotKeyID.signature == center.signature else { return OSStatus(eventNotHandledErr) }
            let isRelease = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            let id = hotKeyID.id
            onMain { center.fire(id, isRelease: isRelease) }
            return noErr
        }, 2, &specs, context, &eventHandler)
    }
}

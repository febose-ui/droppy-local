import Carbon.HIToolbox
import CoreServices
import Foundation

/// Carbon hotkey registration for Pulse.
///
/// This mirrors `HotKeyCenter`'s public shape (register → Bool, callbacks via
/// `onMain`, no Accessibility permission) but uses Pulse's own four-character
/// signature and a high ID range. `HotKeyCenter` is private to its file and
/// hands out IDs starting at 1 with the shared "DRPY" signature; a second
/// instance would both fail to register and cross-fire the other's handlers.
/// Keeping this small registration here is what makes `LauncherCenter`
/// self-contained for the lead to start/stop from AppDelegate.
@MainActor
final class LauncherHotKeyCenter {
    private let signature: OSType = 0x5055_4C53 // "PULS"
    private var handlers: [UInt32: () -> Void] = [:]
    private var hotKeys: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    /// Well clear of the 1-based IDs another `HotKeyCenter` instance hands out.
    private var nextID: UInt32 = 9_000

    @discardableResult
    func register(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> Bool {
        registerDetailed(keyCode: keyCode, modifiers: modifiers, action: action) == .registered
    }

    /// Same registration, with Carbon's answer kept: `.registered`,
    /// `.alreadyTaken` when someone else owns the combo, `.failed` with the
    /// raw status otherwise — `LauncherCenter` surfaces this instead of a
    /// bare false.
    @discardableResult
    func registerDetailed(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> HotKeyRegistration {
        guard (0...127).contains(keyCode), let code = UInt32(exactly: keyCode),
              let flags = UInt32(exactly: modifiers) else { return .failed(OSStatus(paramErr)) }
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
        guard status == noErr, let ref else {
            return .of(status == noErr ? OSStatus(paramErr) : status)
        }
        nextID += 1
        hotKeys.append(ref)
        handlers[id] = action
        return .registered
    }

    func unregisterAll() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        handlers.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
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
            guard status == noErr, hotKeyID.signature == 0x5055_4C53 else { return OSStatus(eventNotHandledErr) }
            let center = Unmanaged<LauncherHotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let id = hotKeyID.id
            onMain { center.handlers[id]?() }
            return noErr
        }, 1, &spec, context, &eventHandler)
    }
}

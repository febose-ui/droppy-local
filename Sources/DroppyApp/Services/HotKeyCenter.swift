import Carbon.HIToolbox
import Foundation

/// System-wide shortcuts through Carbon's hot key API. Unlike an `NSEvent`
/// global key monitor this needs no Accessibility permission, which an ad-hoc
/// signed build loses every time it is rebuilt.
@MainActor
final class HotKeyCenter {
    private var handlers: [UInt32: () -> Void] = [:]
    /// Called when the keys are let go: hold-to-talk.
    private var releaseHandlers: [UInt32: () -> Void] = [:]
    private var hotKeys: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private let signature: OSType = 0x4452_5059 // "DRPY"

    /// Registers a shortcut; returns false if another app already owns it.
    @discardableResult
    func register(keyCode: Int, modifiers: Int, action: @escaping () -> Void, release: (() -> Void)? = nil) -> Bool {
        installHandlerIfNeeded()
        let id = UInt32(handlers.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode),
            UInt32(modifiers),
            EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return false }
        hotKeys.append(ref)
        handlers[id] = action
        if let release { releaseHandlers[id] = release }
        return true
    }

    func unregisterAll() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        handlers.removeAll()
        releaseHandlers.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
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
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let id = hotKeyID.id
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            onMain { released ? center.releaseHandlers[id]?() : center.handlers[id]?() }
            return noErr
        }, 2, &specs, context, &eventHandler)
    }
}

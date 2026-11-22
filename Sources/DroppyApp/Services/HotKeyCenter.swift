import Carbon.HIToolbox
import CoreServices
import Foundation

/// What `RegisterEventHotKey` answered for one combo. `.inactive` is a
/// state, not a result — `registerDetailed` never returns it; a caller sets
/// it while the feature is off so a row can show "nothing registered yet"
/// without pretending a refusal happened.
enum HotKeyRegistration: Equatable, Sendable {
    case inactive
    /// The combo is registered to us.
    case registered
    /// Someone already owns the combo: another app's global hotkey, or a
    /// duplicate of our own (`eventHotKeyExistsErr`/`eventHotKeyInvalidErr`).
    case alreadyTaken
    /// Refused for another reason; the raw status is kept for the log.
    case failed(OSStatus)

    /// Maps a `RegisterEventHotKey` status onto the honest cases.
    static func of(_ status: OSStatus) -> HotKeyRegistration {
        if status == noErr { return .registered }
        if status == eventHotKeyExistsErr || status == eventHotKeyInvalidErr { return .alreadyTaken }
        return .failed(status)
    }
}

/// A macOS behaviour a key combo collides with even though Carbon would let
/// us register it. `message` is a localized single sentence a settings row
/// can show as-is; `owner` names who holds the behaviour today.
struct HotKeyAdvisory: Equatable, Sendable {
    let combo: KeyCombo
    let owner: String
    let message: String
}

/// The system behaviours a shortcut can collide with even when
/// `RegisterEventHotKey` would let us take it. Checked *before* registration,
/// so a warning never has to wait for a refusal — the headline case is
/// Option-Space, which registers fine but eats the system non-breaking-space
/// text entry in every app.
enum HotKeyAdvisor {
    private struct Entry {
        let combo: KeyCombo
        let owner: String
        /// L10n.f pattern: the combo's glyph display fills %@.
        let format: String
    }

    /// Apple's default Space-bar bindings plus text-entry behaviours.
    /// Order is the table's own; the NBSP note is intentionally first.
    private static let entries: [Entry] = [
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: optionKey),
              owner: "macOS",
              format: "%@ types a non-breaking space in every app."),
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey),
              owner: "Spotlight",
              format: "%@ opens Spotlight search."),
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey | optionKey),
              owner: "Spotlight",
              format: "%@ opens the Finder search window."),
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: controlKey),
              owner: "Input Sources",
              format: "%@ selects the previous input source."),
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: controlKey | optionKey),
              owner: "Input Sources",
              format: "%@ selects the next input source."),
        Entry(combo: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey | controlKey),
              owner: "Emoji & Symbols",
              format: "%@ opens the character viewer."),
    ]

    /// Every behaviour `combo` is known to collide with. A pure table lookup
    /// — safe to call before `register` or while a row draws.
    static func advisories(for combo: KeyCombo) -> [HotKeyAdvisory] {
        entries.filter { $0.combo == combo }.map {
            HotKeyAdvisory(combo: $0.combo, owner: $0.owner, message: L10n.f($0.format, combo.display))
        }
    }

    /// The sentence a settings row shows when a combo is refused: the known
    /// rival when the table has one, the generic owner-keeps-it note
    /// otherwise.
    static func refusalNote(for combo: KeyCombo) -> String {
        if let advisory = advisories(for: combo).first {
            return L10n.f("%@ Pick a different shortcut — %@ keeps it.", advisory.message, advisory.owner)
        }
        return L10n.f("%@ is already in use by another app or macOS. Pick a different shortcut below — it stays with its owner.", combo.display)
    }
}

/// System-wide shortcuts through Carbon's hot key API. Unlike an `NSEvent`
/// global key monitor this needs no Accessibility permission, which an ad-hoc
/// signed build loses every time it is rebuilt.
@MainActor
final class HotKeyCenter {
    private var handlers: [UInt32: () -> Void] = [:]
    private var hotKeys: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private let signature: OSType = 0x4452_5059 // "DRPY"

    /// Registers a shortcut; returns false if another app already owns it.
    @discardableResult
    func register(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> Bool {
        registerDetailed(keyCode: keyCode, modifiers: modifiers, action: action) == .registered
    }

    /// Same registration, with Carbon's answer kept: `.registered`,
    /// `.alreadyTaken` when someone else owns the combo, `.failed` with the
    /// raw status otherwise.
    @discardableResult
    func registerDetailed(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> HotKeyRegistration {
        guard (0...127).contains(keyCode), let code = UInt32(exactly: keyCode),
              let flags = UInt32(exactly: modifiers) else { return .failed(OSStatus(paramErr)) }
        installHandlerIfNeeded()
        let id = UInt32(handlers.count + 1)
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
            guard status == noErr else { return status }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let id = hotKeyID.id
            onMain { center.handlers[id]?() }
            return noErr
        }, 1, &spec, context, &eventHandler)
    }
}

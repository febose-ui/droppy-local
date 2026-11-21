import AppKit
import ApplicationServices
import Foundation

/// A default keyboard shortcut per provider. Keystrokes are sent through
/// System Events, so they need Accessibility (and Automation for System
/// Events) granted by the owner — requested only from an explicit click, never
/// at launch. Shortcuts assume the app's default bindings; a remapped binding
/// is reported honestly as a failure rather than guessed at.
enum CallControlMap {
    /// Exact label required for anything this build cannot drive.
    static let notControllable = "Not controllable in this build"

    static func capabilities(for provider: CallProvider) -> CallCapabilitySet {
        switch provider {
        case .zoom:
            return CallCapabilitySet(provider: .zoom, controls: [
                .mute: .available(Keystroke(key: "a", command: true, shift: true)),
                .camera: .available(Keystroke(key: "v", command: true, shift: true)),
                .share: .available(Keystroke(key: "s", command: true, shift: true)),
                .leave: .available(Keystroke(key: "w", command: true)),
            ], defaultTarget: "zoom.us")
        case .teams:
            return CallCapabilitySet(provider: .teams, controls: [
                .mute: .available(Keystroke(key: "m", command: true, shift: true)),
                .camera: .available(Keystroke(key: "o", command: true, shift: true)),
                .share: .available(Keystroke(key: "e", command: true, shift: true)),
                .leave: .available(Keystroke(key: "w", command: true)),
            ], defaultTarget: "Microsoft Teams")
        case .googleMeet:
            // Browser shortcuts go to whichever browser owns the meeting tab;
            // the live target comes from the window, not from this map.
            return CallCapabilitySet(provider: .googleMeet, controls: [
                .mute: .available(Keystroke(key: "d", command: true)),
                .camera: .available(Keystroke(key: "e", command: true)),
                .share: .available(Keystroke(key: "s", command: true, shift: true)),
                .leave: .available(Keystroke(key: "w", command: true)),
            ], defaultTarget: nil)
        case .webex:
            return unavailableSet(for: .webex, reason: "Webex shortcuts are not verified in this build.")
        case .unknown:
            return unavailableSet(for: .unknown, reason: "Unrecognised meeting provider.")
        }
    }

    private static func unavailableSet(for provider: CallProvider, reason: String) -> CallCapabilitySet {
        let controls = Dictionary(uniqueKeysWithValues: CallControl.allCases.map {
            ($0, ControlAvailability.unavailable(reason: reason))
        })
        return CallCapabilitySet(provider: provider, controls: controls, defaultTarget: nil)
    }
}

/// Pure AppleScript source construction. Values are quoted and sanitised so a
/// window title or process name can never break out of its string literal.
enum AppleScriptBuilder {
    /// Escapes backslashes and double quotes, and drops line separators so a
    /// value stays inside one AppleScript string literal.
    static func quote(_ value: String) -> String {
        let oneLine = value.filter { $0 != "\n" && $0 != "\r" }
        let escaped = oneLine
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func modifiers(_ key: Keystroke) -> String {
        var parts: [String] = []
        if key.command { parts.append("command down") }
        if key.shift { parts.append("shift down") }
        if key.option { parts.append("option down") }
        if key.control { parts.append("control down") }
        return parts.joined(separator: ", ")
    }

    static func keystrokeScript(process: String, key: Keystroke) -> String {
        let using = modifiers(key)
        let clause = using.isEmpty ? "" : " using {\(using)}"
        return """
        tell application "System Events"
            tell process \(quote(process))
                keystroke \(quote(key.key))\(clause)
            end tell
        end tell
        """
    }
}

/// Feature switch, owned by this module so SettingsModel stays untouched. The
/// lead can surface it under Settings › Live Activities.
enum CallSettings {
    static let controlsEnabledKey = "settings.meetings.controls"

    static func controlsEnabled(_ defaults: UserDefaults = .droppy) -> Bool {
        defaults.object(forKey: controlsEnabledKey) as? Bool ?? false
    }

    static func setControlsEnabled(_ enabled: Bool, _ defaults: UserDefaults = .droppy) {
        defaults.set(enabled, forKey: controlsEnabledKey)
    }
}

enum CallPermission: Equatable, Sendable {
    case accessibility
    case automation

    var settingsURL: URL {
        switch self {
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .automation:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        }
    }

    var label: String {
        switch self {
        case .accessibility: "Accessibility access needed to send meeting keys."
        case .automation: "Automation access needed to control System Events."
        }
    }
}

enum CallScriptResult {
    case success
    case denied
    case failed(String)
}

/// The outcome shown under the card. Nothing here runs a script; it only
/// reports what an explicit click did (or why it could not).
enum CallControlResult: Equatable, Sendable {
    case ran(CallControl)
    case featureOff
    case unavailable(String)
    case needsPermission(CallPermission)
    case failed(String)

    var statusLine: String {
        switch self {
        case .ran(let control): "\(control.label) sent."
        case .featureOff: "Turn on meeting controls in Settings first."
        case .unavailable(let reason): reason
        case .needsPermission(let permission): permission.label
        case .failed(let reason): reason
        }
    }
}

/// Executes one control after an explicit click. Every side effect is behind
/// `perform`; detection, classification and rendering never call it. All
/// dependencies are injectable so tests stay pure and never send real keys.
struct CallControlExecutor {
    var defaults: UserDefaults = .droppy
    var isEnabled: (UserDefaults) -> Bool = { CallSettings.controlsEnabled($0) }
    var accessibilityGranted: () -> Bool = { AXIsProcessTrusted() }
    var openPermissionSettings: (CallPermission) -> Void = { permission in
        onMain { NSWorkspace.shared.open(permission.settingsURL) }
    }
    var runScript: (String) -> CallScriptResult = { source in
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return .success }
        let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
        // -1743 / -25211 are the Automation authorisation errors.
        if code == -1743 || code == -25211 { return .denied }
        return .failed("The app refused the shortcut (error \(code)). Check its default bindings.")
    }

    @discardableResult
    func perform(_ control: CallControl, on session: CallSession?) -> CallControlResult {
        guard let session else { return .unavailable("No active call to control.") }

        let key: Keystroke
        switch session.capabilities.availability(for: control) {
        case .unavailable(let reason):
            return .unavailable("\(CallControlMap.notControllable) — \(reason)")
        case .available(let shortcut):
            key = shortcut
        }

        // The feature is off by default; this is the only place a permission
        // can be requested, and only after the owner turned it on and clicked.
        guard isEnabled(defaults) else { return .featureOff }
        guard accessibilityGranted() else {
            openPermissionSettings(.accessibility)
            return .needsPermission(.accessibility)
        }

        let script = AppleScriptBuilder.keystrokeScript(process: session.targetProcess, key: key)
        switch runScript(script) {
        case .success:
            return .ran(control)
        case .denied:
            openPermissionSettings(.automation)
            return .needsPermission(.automation)
        case .failed(let reason):
            return .failed(reason)
        }
    }
}

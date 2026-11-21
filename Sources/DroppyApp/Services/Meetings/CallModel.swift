import Foundation

// MARK: - Provider

/// The meeting providers Droppy can recognise and, where stated, drive. This
/// is our own classification, not a vendor SDK: no maker name is copied into
/// artwork or code beyond the plain string a person needs to identify a call.
enum CallProvider: String, Sendable, CaseIterable, Equatable {
    case zoom
    case teams
    case googleMeet
    case webex
    case unknown

    init?(name: String) {
        switch name.lowercased() {
        case "zoom": self = .zoom
        case "microsoft teams": self = .teams
        case "google meet": self = .googleMeet
        case "webex": self = .webex
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .zoom: "Zoom"
        case .teams: "Microsoft Teams"
        case .googleMeet: "Google Meet"
        case .webex: "Webex"
        case .unknown: "Meeting"
        }
    }

    /// A generic SF Symbol, deliberately not a maker's logo.
    var symbolName: String {
        switch self {
        case .unknown: "questionmark.video"
        default: "video"
        }
    }
}

// MARK: - Controls

/// The four meeting controls the card can offer. Every one maps to a default
/// keyboard shortcut in `CallControlMap`; none runs until a person clicks it.
enum CallControl: String, Sendable, CaseIterable, Equatable {
    case mute
    case camera
    case share
    case leave

    var label: String {
        switch self {
        case .mute: "Mute"
        case .camera: "Camera"
        case .share: "Share"
        case .leave: "Leave"
        }
    }

    var symbolName: String {
        switch self {
        case .mute: "mic.slash"
        case .camera: "video.slash"
        case .share: "rectangle.on.rectangle"
        case .leave: "phone.down"
        }
    }
}

/// A modifier-safe description of a keystroke. Pure value type so the command
/// builder can be tested without sending any real keys.
struct Keystroke: Equatable, Sendable {
    let key: String
    var command = false
    var shift = false
    var option = false
    var control = false
}

/// Either a driveable shortcut or an honest reason why this build cannot drive
/// the control. A `unavailable` case is always shown with a label, never as a
/// switch that silently does nothing.
enum ControlAvailability: Equatable, Sendable {
    case available(Keystroke)
    case unavailable(reason: String)

    /// The text a control shows when it cannot be driven. The caller prefixes
    /// `CallControlMap.notControllable` so no dead switch is ever implied.
    var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// The capability set for one provider: what can be driven, under which
/// default keystroke, and which app process to aim at when there is no live
/// window owner to copy.
struct CallCapabilitySet: Equatable, Sendable {
    let provider: CallProvider
    let controls: [CallControl: ControlAvailability]
    let defaultTarget: String?

    func availability(for control: CallControl) -> ControlAvailability {
        controls[control] ?? .unavailable(reason: "This control is not supported for \(provider.displayName).")
    }

    var isEntirelyUnavailable: Bool {
        CallControl.allCases.allSatisfy { availability(for: $0).unavailableReason != nil }
    }
}

// MARK: - Session

/// One detected call. Built only from public signals (a window title and the
/// list of running apps); it holds no URLs, account names or private data.
struct CallSession: Equatable, Sendable {
    let provider: CallProvider
    let title: String
    /// The process AppleScript should target (the native app or the browser
    /// that owns the meeting tab).
    let targetProcess: String
    let startedAt: Date
    let capabilities: CallCapabilitySet

    var providerName: String { provider.displayName }

    func elapsed(now: Date = Date()) -> TimeInterval {
        max(0, now.timeIntervalSince(startedAt))
    }
}

/// The result of classifying a meeting URL. Returned by `MeetingLinks.classify`
/// without opening anything.
struct MeetingClassification: Equatable, Sendable {
    let provider: CallProvider
    let providerName: String
    let capabilities: CallCapabilitySet
}

// MARK: - Events

/// CallMonitor publishes here so the lead can feed a Live Activity or the pill
/// without this module owning AppDelegate.
enum CallEvents {
    static let statusChanged = Notification.Name("droppy.call.statusChanged")
    static let sessionKey = "session"
}

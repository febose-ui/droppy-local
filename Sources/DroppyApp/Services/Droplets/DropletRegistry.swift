import Foundation

// MARK: - Settings keys
//
// Raw constants owned by the droplet files. The lead reads these through
// `UserDefaults.droppy` (or `SettingsKey.bool`); nothing here edits
// SettingsModel.swift. Each droplet is off until its key is set to true.

enum DropletKeys {
    static let timer = "settings.droplet.timer"
    static let weather = "settings.droplet.weather"
    static let calculator = "settings.droplet.calculator"
    static let windowSnap = "settings.droplet.windowSnap"
    static let voiceTranscribe = "settings.droplet.voiceTranscribe"
    static let actionRing = "settings.droplet.actionRing"
    static let emojiPicker = "settings.droplet.emojiPicker"
    static let translate = "settings.droplet.translate"
    static let cameraMirror = "settings.droplet.cameraMirror"
    static let breather = "settings.droplet.breather"

    // Values for a droplet, not the on/off switch itself.
    static let ringActions = "settings.droplet.ring.actions"
    static let breatherInterval = "settings.droplet.breather.interval"
    static let timerFocusMinutes = "settings.droplet.timer.focusMinutes"
    static let timerShortMinutes = "settings.droplet.timer.shortMinutes"
    static let timerLongMinutes = "settings.droplet.timer.longMinutes"
}

// MARK: - Permissions

/// A permission a droplet may need. The app never auto-enables a droplet: the
/// lead shows `explanation` when the owner turns it on and calls the droplet's
/// request method from that same action. Nothing is requested at launch.
enum DropletPermission: String, Hashable, Sendable {
    case accessibility
    case speech
    case location
    case camera
    case bluetooth

    var title: String {
        switch self {
        case .accessibility: L10n.s("Accessibility")
        case .speech: L10n.s("Speech Recognition")
        case .location: L10n.s("Location")
        case .camera: L10n.s("Camera")
        case .bluetooth: L10n.s("Bluetooth")
        }
    }

    /// Plain language for the consent prompt. The lead should show this text
    /// before asking, so a switch never enables something silently.
    var explanation: String {
        switch self {
        case .accessibility:
            L10n.s("Window Snap needs Accessibility to move and resize your frontmost windows. Droppy only looks at window position and title to do this; it never records your input. This is asked for only when you turn Window Snap on.")
        case .speech:
            L10n.s("Voice Transcribe uses Apple's on-device speech recognizer, so audio stays on this Mac and is not sent to Apple. Permission is asked for only when you turn Voice Transcribe on.")
        case .location:
            L10n.s("Weather uses your approximate location to ask Open-Meteo for a local forecast. Location is asked for only when you turn Weather on, is not stored, and is never sent anywhere except Open-Meteo as coordinates.")
        case .camera:
            L10n.s("Camera Mirror needs the built-in camera to show your reflection. The preview stays on this Mac: it is never recorded, saved, or sent anywhere. Permission is asked for only when you turn Camera on.")
        case .bluetooth:
            L10n.s("This droplet reads the charge level of nearby Bluetooth devices. Permission is asked for only when you turn it on.")
        }
    }
}

// MARK: - Capability descriptor

/// What the store needs to know about one droplet. `storeName` matches
/// `DropletItem.name` so the lead can look a capability up by row.
struct DropletCapability: Identifiable, Sendable {
    let storeName: String
    let settingsKey: String
    let title: String
    let symbol: String
    let summary: String
    let permissionRequirement: DropletPermission?
    let isAvailableOnThisMac: Bool

    var id: String { storeName }
}

/// A small, uniform lifecycle. The lead owns AppDelegate and wires start/stop
/// and preference changes; a service never enables itself in `start()`.
@MainActor
protocol DropletStartable: AnyObject {
    var isEnabled: Bool { get }
    func start()
    func stop()
    func settingsChanged()
}

/// Shared registry of the part-A droplets. The lead calls `startAll()` at
/// launch, `settingsChanged(_:)` when a store row toggles, and `stopAll()` on
/// quit. Services register themselves lazily so a review/test run that never
/// opens the island pays nothing.
@MainActor
final class DropletRegistry {
    static let shared = DropletRegistry()
    private init() {}

    nonisolated static let capabilities: [DropletCapability] = {
        let translationReady = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15
        return [
            DropletCapability(storeName: "Timer", settingsKey: DropletKeys.timer,
                              title: L10n.s("Timer"), symbol: "timer",
                              summary: L10n.s("A Pomodoro countdown with focus and break phases."),
                              permissionRequirement: nil, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Weather", settingsKey: DropletKeys.weather,
                              title: L10n.s("Weather"), symbol: "cloud.sun.fill",
                              summary: L10n.s("The current forecast from Open-Meteo, no account."),
                              permissionRequirement: .location, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Calculator", settingsKey: DropletKeys.calculator,
                              title: L10n.s("Calculator"), symbol: "equal.circle.fill",
                              summary: L10n.s("A safe calculator that never evaluates arbitrary code."),
                              permissionRequirement: nil, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Window Snap", settingsKey: DropletKeys.windowSnap,
                              title: L10n.s("Window Snap"), symbol: "rectangle.split.2x2.fill",
                              summary: L10n.s("Snap the frontmost window into halves and quarters."),
                              permissionRequirement: .accessibility, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Voice Transcribe", settingsKey: DropletKeys.voiceTranscribe,
                              title: L10n.s("Voice Transcribe"), symbol: "waveform",
                              summary: L10n.s("On-device dictation through Apple's Speech framework."),
                              permissionRequirement: .speech, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Ring", settingsKey: DropletKeys.actionRing,
                              title: L10n.s("Ring"), symbol: "circle.circle.fill",
                              summary: L10n.s("A radial menu of your own actions on one shortcut."),
                              permissionRequirement: nil, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Emoji Picker", settingsKey: DropletKeys.emojiPicker,
                              title: L10n.s("Emoji Picker"), symbol: "face.smiling.fill",
                              summary: L10n.s("Search local emoji and copy one with the keyboard."),
                              permissionRequirement: nil, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Translate", settingsKey: DropletKeys.translate,
                              title: L10n.s("Translate"), symbol: "character.bubble.fill",
                              summary: translationReady
                                ? L10n.s("On-device translation between common languages.")
                                : L10n.s("Coming later — on-device Translation needs macOS 15."),
                              permissionRequirement: nil, isAvailableOnThisMac: translationReady),
            DropletCapability(storeName: "Camera", settingsKey: DropletKeys.cameraMirror,
                              title: L10n.s("Camera"), symbol: "video.fill",
                              summary: L10n.s("A live mirror from the built-in camera."),
                              permissionRequirement: .camera, isAvailableOnThisMac: true),
            DropletCapability(storeName: "Breather", settingsKey: DropletKeys.breather,
                              title: L10n.s("Breather"), symbol: "leaf.fill",
                              summary: L10n.s("Gentle reminders to rest your eyes and stretch."),
                              permissionRequirement: nil, isAvailableOnThisMac: true),
        ]
    }()

    nonisolated static func capability(for storeName: String) -> DropletCapability? {
        capabilities.first { $0.storeName == storeName }
    }

    private var services: [String: any DropletStartable] = [:]

    static func enabledDropletKeys(defaults: UserDefaults) -> [String] {
        capabilities.filter { defaults.bool(forKey: $0.settingsKey) }.map(\.settingsKey)
    }

    /// Callers sometimes hand a settings key and sometimes a store name (the
    /// store pane knows rows by name). Both resolve to the same service, so a
    /// toggle or open never silently misses its droplet.
    private func serviceKey(for name: String) -> String {
        if Self.capabilities.contains(where: { $0.settingsKey == name }) { return name }
        return Self.capabilities.first { $0.storeName == name }?.settingsKey ?? name
    }

    private func registerIfNeeded(_ name: String) -> (any DropletStartable)? {
        let key = serviceKey(for: name)
        if let service = services[key] { return service }
        let service: (any DropletStartable)?
        switch key {
        case DropletKeys.timer: service = TimerDropletService.shared
        case DropletKeys.weather: service = WeatherService.shared
        case DropletKeys.calculator: service = CalculatorDropletService.shared
        case DropletKeys.windowSnap: service = WindowSnapDropletService.shared
        case DropletKeys.voiceTranscribe: service = VoiceTranscribeService.shared
        case DropletKeys.actionRing: service = ActionRingService.shared
        case DropletKeys.emojiPicker: service = EmojiPickerService.shared
        case DropletKeys.translate: service = TranslateService.shared
        case DropletKeys.cameraMirror: service = CameraMirrorService.shared
        case DropletKeys.breather: service = BreatherService.shared
        default: service = nil
        }
        guard let service else { return nil }
        services[key] = service
        DropletSurfaceWiring.install()
        return service
    }

    /// The service behind a settings key or a store name, for a view or a
    /// store row.
    func service(for settingsKey: String) -> (any DropletStartable)? {
        registerIfNeeded(settingsKey)
    }

    func startAll() {
        for key in Self.enabledDropletKeys(defaults: .droppy) {
            registerIfNeeded(key)?.start()
        }
    }

    func stopAll() {
        services.values.forEach { $0.stop() }
    }

    func settingsChangedAll() {
        for key in Self.enabledDropletKeys(defaults: .droppy) {
            _ = registerIfNeeded(key)
        }
        services.values.forEach { $0.settingsChanged() }
    }

    func settingsChanged(_ settingsKey: String) {
        registerIfNeeded(settingsKey)?.settingsChanged()
    }

    func start(_ settingsKey: String) {
        registerIfNeeded(settingsKey)?.start()
    }

    func stop(_ settingsKey: String) {
        registerIfNeeded(settingsKey)?.stop()
    }
}

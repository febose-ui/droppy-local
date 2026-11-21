import Foundation

/// Pure language-pair rules and the honest availability label. The live model
/// call is injected by the lead (`TranslateService.translator`) so this droplet
/// compiles against the macOS 14 SDK without importing the macOS 15-only
/// Translation framework. That seam is exactly where a `TranslationSession`
/// goes on macOS 15; on older systems the UI shows the reason instead of a
/// dead switch.
enum TranslateDroplet {
    static let supportedLanguages: [String] = [
        "en", "fr", "es", "de", "it", "pt", "ja", "ko", "zh", "ar", "hi", "ru",
    ]

    static func displayName(for code: String) -> String {
        switch code.lowercased() {
        case "en": "English"
        case "fr": "French"
        case "es": "Spanish"
        case "de": "German"
        case "it": "Italian"
        case "pt": "Portuguese"
        case "ja": "Japanese"
        case "ko": "Korean"
        case "zh": "Chinese"
        case "ar": "Arabic"
        case "hi": "Hindi"
        case "ru": "Russian"
        default: code.uppercased()
        }
    }

    static func isValidPair(from source: String, to target: String) -> Bool {
        let a = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return supportedLanguages.contains(a) && supportedLanguages.contains(b) && a != b
    }

    static func supportsOnDeviceTranslation(majorVersion: Int) -> Bool {
        majorVersion >= 15
    }

    static func availabilityLabel(majorVersion: Int) -> String {
        supportsOnDeviceTranslation(majorVersion: majorVersion)
            ? "On-device Translation is ready on macOS 15."
            : "Coming later — on-device Translation needs macOS 15."
    }

    static var currentMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }
}

@MainActor
final class TranslateService: ObservableObject, DropletStartable {
    static let shared = TranslateService()

    @Published var sourceLanguage = "en"
    @Published var targetLanguage = "fr"
    @Published var inputText = ""
    @Published private(set) var outputText = ""
    @Published private(set) var statusText = ""

    /// The lead wires an on-device translator here, gated with
    /// `#available(macOS 15, *)` and Apple's Translation framework. Until then,
    /// the droplet still validates pairs and explains why it can't translate.
    var translator: ((String, String, String) async throws -> String)?

    let defaults: UserDefaults
    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.translate) }
    var isAvailableHere: Bool { TranslateDroplet.supportsOnDeviceTranslation(majorVersion: TranslateDroplet.currentMajorVersion) }
    var availabilityLabel: String { TranslateDroplet.availabilityLabel(majorVersion: TranslateDroplet.currentMajorVersion) }

    func start() { refreshStatus() }
    func stop() {}
    func settingsChanged() { refreshStatus() }

    private func refreshStatus() {
        guard isEnabled else { statusText = ""; return }
        statusText = isAvailableHere ? "" : availabilityLabel
    }

    func translate() async {
        guard isEnabled else { return }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { outputText = ""; return }
        guard TranslateDroplet.isValidPair(from: sourceLanguage, to: targetLanguage) else {
            statusText = "Pick two different supported languages."
            return
        }
        guard isAvailableHere, let translator else {
            statusText = availabilityLabel
            outputText = ""
            return
        }
        statusText = ""
        do {
            let translated = try await translator(sourceLanguage, targetLanguage, text)
            outputText = translated
        } catch {
            statusText = "Translation didn't finish. Try again."
            outputText = ""
        }
    }
}

import Foundation
#if canImport(Translation)
@preconcurrency import Translation
#endif

/// Pure language-pair rules and the honest availability label. The live
/// translation runs through a presented `TranslationSession` on macOS 15+
/// (`TranslateService.translate(with:)`); below macOS 15 the droplet still
/// validates pairs and shows the honest "Coming later" reason instead of a
/// dead switch.
enum TranslateDroplet {
    static let supportedLanguages: [String] = [
        "en", "fr", "es", "de", "it", "pt", "ja", "ko", "zh", "ar", "hi", "ru",
    ]

    static func displayName(for code: String) -> String {
        switch code.lowercased() {
        case "en": L10n.s("English")
        case "fr": L10n.s("French")
        case "es": L10n.s("Spanish")
        case "de": L10n.s("German")
        case "it": L10n.s("Italian")
        case "pt": L10n.s("Portuguese")
        case "ja": L10n.s("Japanese")
        case "ko": L10n.s("Korean")
        case "zh": L10n.s("Chinese")
        case "ar": L10n.s("Arabic")
        case "hi": L10n.s("Hindi")
        case "ru": L10n.s("Russian")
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
            ? L10n.s("On-device Translation is ready on macOS 15.")
            : L10n.s("Coming later — on-device Translation needs macOS 15.")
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

    /// Test seam: a stubbed translator instead of a `TranslationSession`.
    /// Production on macOS 15+ uses `translate(with:)`; this stays for tests
    /// and as the pre-15 fallback path, which never claims it can output.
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
            outputText = ""
            statusText = L10n.s("Pick two different supported languages.")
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
            guard !Task.isCancelled else { return }
            outputText = translated
        } catch is CancellationError {
            return
        } catch {
            statusText = L10n.s("Translation didn't finish. Try again.")
            outputText = ""
        }
    }

#if canImport(Translation)
    /// The real path on macOS 15+: a `TranslationSession` handed over from the
    /// view's `.translationTask`, so the system presents its translation UI
    /// and downloads a supported language pair when needed. `outputText` only
    /// ever carries text the session actually produced — an unsupported pair
    /// or a failed session is a status line, never silent.
    @available(macOS 15, *)
    func translate(with session: TranslationSession) async {
        guard isEnabled else { return }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { outputText = ""; return }
        guard TranslateDroplet.isValidPair(from: sourceLanguage, to: targetLanguage) else {
            outputText = ""
            statusText = L10n.s("Pick two different supported languages.")
            return
        }
        let status = await LanguageAvailability().status(
            from: Locale.Language(identifier: sourceLanguage),
            to: Locale.Language(identifier: targetLanguage))
        guard status != .unsupported else {
            outputText = ""
            statusText = L10n.s("On-device Translation doesn't cover that language pair.")
            return
        }
        statusText = ""
        do {
            let response = try await session.translate(text)
            guard !Task.isCancelled else { return }
            outputText = response.targetText
        } catch is CancellationError {
            return
        } catch {
            outputText = ""
            statusText = L10n.s("Translation didn't finish. Try again.")
        }
    }
#endif
}

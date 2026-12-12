import Foundation
import os
import SwiftUI

/// Runtime resolver for `Resources/Localizable.xcstrings`.
///
/// SwiftPM `.process` ships the catalog as *raw JSON* inside the nested
/// `DroppyApp_DroppyApp.bundle`; Foundation never parses it, so
/// `Text("literal")`/`String(localized:)` can only ever render English in this
/// package. Every user-facing string goes through `L10n.s` / `L10n.text`
/// instead — the catalog key is the English text, resolved against the active
/// language (`settings.language` → `AppleLanguages` → "en" fallback).
///
/// The picker writes both the app's own key and `AppleLanguages` in the Droppy
/// defaults domain, then bumps `revision`; window roots carry
/// `.id(L10n.shared.revision)` so the visible surface re-renders immediately.
final class L10n: ObservableObject, @unchecked Sendable {
    // Invariant: `revision` is read by SwiftUI and mutated only through `onMain`;
    // the static locale override is separately protected by `overrideLocaleLock`.
    static let shared = L10n()

    /// Bumped on every language switch; window roots re-render on `.id`.
    @Published private(set) var revision = 0

    /// key → locale → translated value, parsed once from the shipped catalog.
    static let catalog: [String: [String: String]] = loadCatalog()

    /// The locale the app is rendering with right now: the in-app choice,
    /// then the app's saved language list, then the system's preferred list.
    static var activeLocale: String {
        resolveLocale(override: overrideLocale,
                      stored: UserDefaults.droppy.object(forKey: "AppleLanguages") as? [String],
                      preferred: Locale.preferredLanguages)
    }

    /// Pure resolution, so "use the system language" is testable without
    /// changing the process's locale.
    static func resolveLocale(override: String?, stored: [String]?, preferred: [String]) -> String {
        if let override { return normalize(override) ?? override }
        if let first = stored?.first, !first.isEmpty { return normalize(first) ?? first }
        if let first = preferred.first, !first.isEmpty { return normalize(first) ?? first }
        return "en"
    }

    private static let overrideLocaleLock = OSAllocatedUnfairLock(initialState: normalize(UserDefaults.droppy.string(forKey: SettingsKey.language)))

    /// Explicit in-app override (`"pt-PT"`, `"en"`, or nil for system).
    static var overrideLocale: String? { overrideLocaleLock.withLock { $0 } }

    static func isEnglishLocale(_ locale: String) -> Bool {
        locale == "en" || locale.hasPrefix("en-") || locale.hasPrefix("en_")
    }

    static func prewarmCatalog() {
        guard !isEnglishLocale(activeLocale) else { return }
        DispatchQueue.global(qos: .userInitiated).async { _ = catalog }
    }

    /// Translate a catalog key. Falls back en → the key itself, so a missing
    /// entry degrades to English, never to a blank string.
    static func s(_ key: String) -> String {
        let locale = activeLocale
        if isEnglishLocale(locale) { return key }
        let entry = catalog[key] ?? [:]
        if let v = entry[locale], !v.isEmpty { return v }
        // Allow "pt" lookups to satisfy a "pt-PT" request and vice versa.
        if locale.hasPrefix("pt"), let v = entry.first(where: { $0.key.hasPrefix("pt") })?.value, !v.isEmpty { return v }
        return entry["en"].flatMap { $0.isEmpty ? nil : $0 } ?? key
    }

    /// `String(format:)` on the resolved pattern.
    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: s(key), arguments: args)
    }

    /// `Text` on the resolved value — the view-side entry point.
    static func text(_ key: String) -> Text { Text(s(key)) }

    /// Apply a picker choice: persist it, point `AppleLanguages` at it (or
    /// restore system order on "en"), and re-render the visible surface.
    static func applyOverride(_ code: String?) {
        let normalized = normalize(code)
        overrideLocaleLock.withLock { $0 = normalized }
        prewarmCatalog()
        let defaults = UserDefaults.droppy
        if let normalized {
            defaults.set(normalized, forKey: SettingsKey.language)
            defaults.set([normalized, "en"], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: SettingsKey.language)
            defaults.removeObject(forKey: "AppleLanguages")
        }
        onMain { shared.revision += 1 }
    }

    /// "pt" / "pt_PT" / "pt-pt" all normalize to the required "pt-PT".
    static func normalize(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        let c = code.replacingOccurrences(of: "_", with: "-").lowercased()
        return c.hasPrefix("pt") ? "pt-PT" : c
    }

    /// Locales the language picker offers.
    static let pickerLocales: [(code: String, label: String)] = [
        ("", "System"),
        ("en", "English"),
        ("pt-PT", "Português (Europeu)"),
    ]

    private static func loadCatalog() -> [String: [String: String]] {
        guard let url = catalogURL(), let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: Any] else { return [:] }
        var out: [String: [String: String]] = [:]
        for (key, raw) in strings {
            guard let entry = raw as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any] else { continue }
            var langs: [String: String] = [:]
            for (locale, locRaw) in localizations {
                guard let loc = locRaw as? [String: Any],
                      let unit = loc["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String else { continue }
                langs[locale] = value
            }
            out[key] = langs
        }
        return out
    }

    /// Find the shipped catalog: inside the nested SwiftPM resource bundle in
    /// the .app, as a sibling of a bare `.build/*/DroppyApp` binary, beside the
    /// xctest bundle in test runs, via `DROPPY_L10N_CATALOG`, or at the repo
    /// path relative to this source file (last resort for tests/dev).
    static func catalogURL() -> URL? {
        let main = Bundle.main
        let moduleBundle = Bundle(for: L10n.self)
        let candidates = [
            ProcessInfo.processInfo.environment["DROPPY_L10N_CATALOG"].map(URL.init(fileURLWithPath:)),
            main.url(forResource: "Localizable", withExtension: "xcstrings"),
            main.resourceURL?.appendingPathComponent("DroppyApp_DroppyApp.bundle/Localizable.xcstrings"),
            main.bundleURL.appendingPathComponent("Contents/Resources/DroppyApp_DroppyApp.bundle/Localizable.xcstrings"),
            main.bundleURL.appendingPathComponent("DroppyApp_DroppyApp.bundle/Localizable.xcstrings"),
            moduleBundle.resourceURL?.appendingPathComponent("DroppyApp_DroppyApp.bundle/Localizable.xcstrings"),
            moduleBundle.bundleURL.deletingLastPathComponent().appendingPathComponent("DroppyApp_DroppyApp.bundle/Localizable.xcstrings"),
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()   // Services
                .deletingLastPathComponent()   // DroppyApp
                .deletingLastPathComponent()   // Sources
                .deletingLastPathComponent()   // repo root
                .appendingPathComponent("Sources/DroppyApp/Resources/Localizable.xcstrings"),
        ]
        return candidates.compactMap { $0 }.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }
}

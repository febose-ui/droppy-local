import Foundation

/// The owner's editable Home layout. Small and synchronous: one JSON blob in
/// the app's own preferences domain, plus a marker so the legacy six-tile grid
/// is written exactly once. The settings key is declared here rather than in
/// the shared registry; the Settings pane can use these two constants.
struct HomeLayoutStore {
    static let layoutKey = "settings.home.widgetLayout.v1"
    static let migratedKey = "settings.home.widgetLayout.migrated.v1"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    /// Reads the saved layout. On first launch only, writes the legacy layout
    /// and sets the marker; an existing blob is never replaced by the default,
    /// and once the marker exists migration never runs again.
    @discardableResult
    func load() -> HomeWidgetLayout {
        if !defaults.bool(forKey: Self.migratedKey) {
            defaults.set(true, forKey: Self.migratedKey)
            if defaults.data(forKey: Self.layoutKey) == nil {
                save(.default)
            }
        }
        // A pre-fix blob can hold emptied pages ([[a], [], [b]], or all-empty
        // when every tile was removed); drop them but keep the tiles that are
        // still placed. Truly page-less data is corrupt and falls back.
        guard let data = defaults.data(forKey: Self.layoutKey),
              let decoded = try? JSONDecoder().decode(HomeWidgetLayout.self, from: data),
              !decoded.pages.isEmpty else { return .default }
        let layout = decoded.compacted
        guard layout.isValid else { return .default }
        return layout
    }

    func save(_ layout: HomeWidgetLayout) {
        guard let data = try? JSONEncoder().encode(layout) else { return }
        defaults.set(data, forKey: Self.layoutKey)
    }
}

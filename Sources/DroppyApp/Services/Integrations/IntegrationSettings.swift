import Foundation

/// Raw preference keys and fixed configuration for the opt-in integrations.
/// Kept here rather than in `SettingsModel.swift` so this area owns its keys.
enum IntegrationSettings {
    /// The local MCP server is OFF until the owner switches it on. Nothing in
    /// this file registers a default of `true`.
    static let mcpEnabledKey = "settings.integrations.mcpEnabled"

    static func isMCPEnabled(defaults: UserDefaults = .droppy) -> Bool {
        defaults.object(forKey: mcpEnabledKey) as? Bool ?? false
    }
}

/// The Finder Service and URL scheme declared in `Info.plist`. The values live
/// here too so code, the property list and tests cannot drift apart.
enum IntegrationServiceConfiguration {
    static let urlScheme = "droppy-local"
    static let servicePortName = "DroppyLocalService"
    static let serviceMessage = "addFilesToDroppyTray:"
    static let serviceMenuItem = "Send to Droppy Local Basket"
    static let fileURLType = "public.file-url"
}

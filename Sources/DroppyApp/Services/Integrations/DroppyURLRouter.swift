import AppKit
import Foundation

/// Commands the app understands from its own `droppy-local` URL scheme.
/// Pure value type so routing is testable without launching the app.
enum DroppyURLCommand: Sendable, Equatable {
    case openIsland
    case openSettings
    case openSettingsRoute(SettingsRoute)
    case openPage(tab: String)
    case addToTray(files: [URL])
    case copyText(String)
}

enum DroppyURLRouteError: Error, Equatable {
    case tooLong
    case malformed
    case unsupportedScheme
    case unexpectedUserInfo
    case unexpectedPort
    case unexpectedFragment
    case unknownHost
    case unknownPath
    case unexpectedQueryKey(String)
    case missingValue(String)
    case duplicateValue(String)
    case invalidTab
    case invalidFileURL
    case tooManyFiles
    case emptyText
    case textTooLong
}

/// Strict, pure parser for `droppy-local://…` URLs. Nothing here touches a
/// service: the caller acts on the returned command on the main actor.
enum DroppyURLRouter {
    static let scheme = IntegrationServiceConfiguration.urlScheme
    static let allowedTabs: Set<String> = ["agents", "usage", "today", "homework", "notes", "home", "music", "clipboard", "shelf"]
    /// Home and Music are one page now (the shelf's Music page); links written
    /// for either still open it.
    static let tabAliases: [String: String] = ["home": "shelf", "music": "shelf"]

    private static let maxURLCharacters = 8_192
    private static let maxTextCharacters = 4_000
    private static let maxTrayFiles = 16

    static func parse(_ string: String) -> Result<DroppyURLCommand, DroppyURLRouteError> {
        guard let url = URL(string: string) else { return .failure(.malformed) }
        return parse(url)
    }

    static func parse(_ url: URL) -> Result<DroppyURLCommand, DroppyURLRouteError> {
        guard url.absoluteString.count <= maxURLCharacters else { return .failure(.tooLong) }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased() else { return .failure(.malformed) }
        guard scheme == Self.scheme else { return .failure(.unsupportedScheme) }
        guard parts.user == nil, parts.password == nil else { return .failure(.unexpectedUserInfo) }
        guard parts.port == nil else { return .failure(.unexpectedPort) }
        guard parts.fragment == nil else { return .failure(.unexpectedFragment) }

        let host = (parts.host ?? "").lowercased()
        let path = parts.path
        let items = parts.queryItems ?? []
        let keys = Set(items.map(\.name))

        switch (host, path) {
        case ("open", "/island"):
            guard keys.isEmpty else { return .failure(.unexpectedQueryKey(keys.sorted().first!)) }
            return .success(.openIsland)

        case ("open", "/settings"):
            if keys.isEmpty {
                return .success(.openSettings)
            }
            guard keys == ["route"] else {
                let extra = keys.subtracting(["route"]).sorted().first!
                return .failure(.unexpectedQueryKey(extra))
            }
            let values = items.filter { $0.name == "route" }.compactMap(\.value)
            if values.isEmpty { return .failure(.missingValue("route")) }
            guard values.count == 1, let rawRoute = values.first else {
                return .failure(.duplicateValue("route"))
            }
            guard let route = SettingsRoute(rawValue: rawRoute) else {
                return .failure(.invalidTab)
            }
            return .success(.openSettingsRoute(route))

        case ("open", "/page"):
            guard keys == ["tab"] else {
                if let extra = keys.subtracting(["tab"]).sorted().first { return .failure(.unexpectedQueryKey(extra)) }
                return .failure(.missingValue("tab"))
            }
            let values = items.filter { $0.name == "tab" }.compactMap(\.value)
            if values.isEmpty { return .failure(.missingValue("tab")) }
            guard values.count == 1, let tab = values.first else { return .failure(.duplicateValue("tab")) }
            guard allowedTabs.contains(tab) else { return .failure(.invalidTab) }
            return .success(.openPage(tab: tabAliases[tab] ?? tab))

        case ("add", "/tray"):
            guard keys == ["url"] else {
                if let extra = keys.subtracting(["url"]).sorted().first { return .failure(.unexpectedQueryKey(extra)) }
                return .failure(.missingValue("url"))
            }
            let rawItems = items.filter { $0.name == "url" }
            let values = rawItems.compactMap(\.value)
            guard !values.isEmpty, values.count == rawItems.count else { return .failure(.missingValue("url")) }
            guard values.count <= maxTrayFiles else { return .failure(.tooManyFiles) }
            var files: [URL] = []
            for value in values {
                guard let file = URL(string: value), file.scheme?.lowercased() == "file",
                      (file.host == nil || file.host?.isEmpty == true || file.host?.lowercased() == "localhost"),
                      !file.path.isEmpty, file.path != "/" else { return .failure(.invalidFileURL) }
                files.append(file)
            }
            return .success(.addToTray(files: files))

        case ("copy", "/text"):
            guard keys == ["text"] else {
                if let extra = keys.subtracting(["text"]).sorted().first { return .failure(.unexpectedQueryKey(extra)) }
                return .failure(.missingValue("text"))
            }
            let values = items.compactMap { $0.name == "text" ? $0.value : nil }
            if values.isEmpty { return .failure(.missingValue("text")) }
            guard values.count == 1, let text = values.first else { return .failure(.duplicateValue("text")) }
            guard !text.isEmpty else { return .failure(.emptyText) }
            guard text.count <= maxTextCharacters else { return .failure(.textTooLong) }
            return .success(.copyText(text))

        default:
            if host.isEmpty || path.isEmpty { return .failure(.malformed) }
            return host == "open" || host == "add" || host == "copy" ? .failure(.unknownPath) : .failure(.unknownHost)
        }
    }
}

/// Performs a parsed command on the main actor. The lead calls this from the
/// URL-handling hook in `AppDelegate`; it deliberately lives outside it.
@MainActor
final class DroppyURLActionHandler {
    static let shared = DroppyURLActionHandler()

    /// Where `/add/tray` files park — injectable so a test can prove the
    /// route without touching real Basket preferences. Default is the
    /// shared outside-app delivery on the app's own domain.
    var deliver: @MainActor ([URL]) -> Void = { _ = BasketDelivery.add($0) }

    func handle(_ command: DroppyURLCommand) {
        switch command {
        case .openIsland:
            NotificationCenter.default.post(name: .droppyOpenNotch, object: nil)
        case .openSettings:
            NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
        case .openSettingsRoute(let route):
            NotificationCenter.default.post(name: .droppyOpenSettings, object: route)
        case .openPage(let tab):
            NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": tab])
        case .addToTray(let files):
            // The Tray page is gone; accepted files park in a Basket slot,
            // the visible file surface.
            deliver(files)
        case .copyText(let text):
            let board = AppRuntime.clipboard
            board.clearContents()
            board.setString(text, forType: .string)
        }
    }
}

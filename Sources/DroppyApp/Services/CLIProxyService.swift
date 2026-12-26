import Foundation
import Security

/// Reads and stores only the CLIProxyAPI management key in this Mac's Keychain.
/// Droppy never reads CLIProxyAPI's config files, OAuth JSONs, or upstream API keys.
enum CLIProxyKeychain {
    static let service = "local.febose.droppy.cliproxy"
    static let account = "management-key"

    private static var blocksLiveKeychain: Bool {
        AppRuntime.isIsolated || NSClassFromString("XCTestCase") != nil
    }

    static func load() -> String? {
        guard !blocksLiveKeychain else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty
        else {
            return nil
        }
        return key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        guard !blocksLiveKeychain else { return true }
        clear()
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func clear() {
        guard !blocksLiveKeychain else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum CLIProxySettings {
    static let baseURLKey = "settings.cliproxy.baseURL"
    static let cachedSnapshotKey = "settings.cliproxy.cachedSnapshot.v1"
    static let defaultBaseURL = "http://127.0.0.1:8317"

    static func normalizedBaseURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            let hostPart = trimmed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? trimmed
            trimmed = "\(isLoopbackHost(hostPart) ? "http" : "https")://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else {
            return nil
        }
        return components.url
    }

    private static func isLoopbackHost(_ authority: String) -> Bool {
        let lower = authority.lowercased()
        let host: String
        if lower.hasPrefix("[") {
            host = lower.split(separator: "]", maxSplits: 1).first.map { $0.dropFirst() }.map(String.init) ?? lower
        } else {
            host = lower.split(separator: ":", maxSplits: 1).first.map(String.init) ?? lower
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }
}

enum CLIProxyQuotaTier: Equatable, Sendable {
    case healthy
    case warning
    case critical

    static func forFraction(_ remainingFraction: Double) -> CLIProxyQuotaTier {
        guard remainingFraction.isFinite else { return .critical }
        if remainingFraction >= 0.50 { return .healthy }
        if remainingFraction >= 0.20 { return .warning }
        return .critical
    }
}

struct CLIProxyLimitWindow: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let label: String
    /// Remaining share from 0.0 (exhausted) to 1.0 (full).
    let remainingFraction: Double
    let resetAt: Date?
    let remainingSeconds: TimeInterval?

    var remainingPercent: Int {
        guard remainingFraction.isFinite else { return 0 }
        return Int((max(0, min(1, remainingFraction)) * 100).rounded())
    }

    var quotaTier: CLIProxyQuotaTier {
        CLIProxyQuotaTier.forFraction(remainingFraction)
    }

    var usedPercent: Int {
        max(0, min(100, 100 - remainingPercent))
    }

    func resetCountdown(now: Date = Date()) -> String? {
        let interval: TimeInterval?
        if let resetAt {
            interval = max(0, resetAt.timeIntervalSince(now))
        } else if let remainingSeconds, remainingSeconds.isFinite, remainingSeconds > 0 {
            interval = remainingSeconds
        } else {
            interval = nil
        }
        guard let seconds = interval, seconds.isFinite else { return nil }
        if seconds < 60 {
            return "<1m"
        }
        let capped = min(seconds, 365 * 86_400)
        let totalMinutes = Int(capped / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        }
        return "\(mins)m"
    }
}

enum CLIProxyAccountStatus: Equatable, Sendable, Codable {
    case active
    case coolingDown(String?)
    case disabled
    case unavailable(String?)
}

struct CLIProxyAccountLimit: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let authIndex: String?
    let rawName: String
    /// Canonical account identity. User-facing surfaces must render
    /// `displayNameForDisplay`; this raw value stays stable for ordering,
    /// replacement and cache equality.
    let displayName: String
    let provider: String
    let plan: String?
    let status: CLIProxyAccountStatus
    let windows: [CLIProxyLimitWindow]
    let quotaError: String?

    /// Email addresses and credential-like labels are masked only at the
    /// render boundary, so snapshots remain canonically comparable while the
    /// UI never exposes account secrets.
    var displayNameForDisplay: String {
        CLIProxyPrivacy.maskedAccountDisplay(displayName)
    }
}

struct CLIProxySnapshot: Equatable, Sendable, Codable {
    let fetchedAt: Date
    let baseURL: String
    let accounts: [CLIProxyAccountLimit]
    let proxyRequests: Int?
    let proxyTokens: Int?

    var accountCountLabel: String {
        accounts.count == 1 ? L10n.s("1 account") : L10n.f("%lld accounts", accounts.count)
    }

    /// Single-pass lowest remaining percentage across all account windows (zero allocations).
    var lowestRemainingPercent: Int? {
        var lowest: Int?
        for account in accounts {
            for win in account.windows {
                let pct = win.remainingPercent
                if let current = lowest {
                    if pct < current { lowest = pct }
                } else {
                    lowest = pct
                }
            }
        }
        return lowest
    }

    var hasLowQuota: Bool {
        if let lowest = lowestRemainingPercent { return lowest <= 15 }
        return false
    }
}

enum CLIProxyError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case missingKey
    case unauthorized
    /// HTTP 429. `retryAfter` is the parsed `Retry-After` delay in seconds,
    /// when the server sent one. The store never retries on its own.
    case rateLimited(retryAfter: TimeInterval?)
    case unreachable(String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.s("Enter a valid http:// or https:// address for CLIProxyAPI.")
        case .missingKey:
            return L10n.s("Enter your CLIProxyAPI management key to connect.")
        case .unauthorized:
            return L10n.s("CLIProxyAPI rejected the management key (HTTP 401/403).")
        case .rateLimited(let retryAfter):
            guard let retryAfter else {
                return L10n.s("CLIProxyAPI is rate-limiting quota checks (HTTP 429). Try again later.")
            }
            return L10n.f(
                "CLIProxyAPI is rate-limiting quota checks (HTTP 429). Try again in %@.",
                Self.retryAfterLabel(retryAfter)
            )
        case .unreachable(let detail):
            return L10n.f("Couldn’t reach CLIProxyAPI (%@).", detail)
        case .unexpectedResponse:
            return L10n.s("CLIProxyAPI returned an unexpected response.")
        }
    }

    /// Compact, locale-neutral duration for `Retry-After` ("45s", "3m", "1h 5m").
    static func retryAfterLabel(_ seconds: TimeInterval) -> String {
        guard !seconds.isNaN, seconds > 0 else { return "0s" }
        let capped = min(seconds, 365 * 86_400)
        let total = Int(capped.rounded(.up))
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours < 24 {
            return remainder > 0 ? "\(hours)h \(remainder)m" : "\(hours)h"
        }
        let days = hours / 24
        return "\(days)d"
    }
}

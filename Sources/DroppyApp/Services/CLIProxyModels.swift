import Foundation
import Security

enum CLIProxySettings {
    static let baseURLKey = "settings.cliproxy.baseURL"
    static let defaultBaseURL = "http://127.0.0.1:8317"

    static func normalizedBaseURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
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
}

struct CLIProxyLimitWindow: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    /// Remaining share from 0.0 (exhausted) to 1.0 (full).
    let remainingFraction: Double
    let resetAt: Date?
    let remainingSeconds: TimeInterval?

    var remainingPercent: Int {
        Int((max(0, min(1, remainingFraction)) * 100).rounded())
    }

    var usedPercent: Int {
        max(0, min(100, 100 - remainingPercent))
    }

    func resetCountdown(now: Date = Date()) -> String? {
        let interval: TimeInterval?
        if let resetAt {
            interval = max(0, resetAt.timeIntervalSince(now))
        } else if let remainingSeconds, remainingSeconds > 0 {
            interval = remainingSeconds
        } else {
            interval = nil
        }
        guard let seconds = interval else { return nil }
        if seconds < 60 {
            return "<1m"
        }
        let totalMinutes = Int(seconds / 60)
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

    var quotaTier: CLIProxyQuotaTier {
        CLIProxyQuotaTier.forFraction(remainingFraction)
    }
}

enum CLIProxyQuotaTier: Equatable, Sendable {
    case healthy
    case warning
    case critical

    static func forFraction(_ remainingFraction: Double) -> CLIProxyQuotaTier {
        if remainingFraction >= 0.50 { return .healthy }
        if remainingFraction >= 0.20 { return .warning }
        return .critical
    }
}

enum CLIProxyAccountStatus: Equatable, Sendable {
    case active
    case coolingDown(String?)
    case disabled
    case unavailable(String?)
}

struct CLIProxyAccountLimit: Identifiable, Equatable, Sendable {
    let id: String
    let authIndex: String?
    let rawName: String
    let displayName: String
    let provider: String
    let plan: String?
    let status: CLIProxyAccountStatus
    let windows: [CLIProxyLimitWindow]
    let quotaError: String?

    var quotaUnavailableMessage: String {
        quotaError ?? L10n.s("No quota windows reported for this account.")
    }
}

struct CLIProxySnapshot: Equatable, Sendable {
    let fetchedAt: Date
    let baseURL: String
    let accounts: [CLIProxyAccountLimit]
    let proxyRequests: Int?
    let proxyTokens: Int?
}

enum CLIProxyError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case missingKey
    case unauthorized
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
        case .unreachable(let detail):
            return L10n.f("Couldn’t reach CLIProxyAPI (%@).", detail)
        case .unexpectedResponse:
            return L10n.s("CLIProxyAPI returned an unexpected response.")
        }
    }
}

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

/// Asynchronous client for CLIProxyAPI's `/v0/management` endpoints.
/// Never reads provider credential files; uses only the management key passed in.
actor CLIProxyClient {
    static let shared = CLIProxyClient()

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let transport: Transport

    init(transport: Transport? = nil) {
        if let transport {
            self.transport = transport
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config)
            self.transport = { request in
                try await session.data(for: request)
            }
        }
    }

    func fetch(baseURL rawBaseURL: String, managementKey rawKey: String, now: Date = Date()) async throws -> CLIProxySnapshot {
        guard let base = CLIProxySettings.normalizedBaseURL(rawBaseURL) else {
            throw CLIProxyError.invalidURL
        }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CLIProxyError.missingKey
        }

        let authData = try await requestJSON(
            base: base,
            path: "/v0/management/auth-files",
            method: "GET",
            body: nil,
            key: key
        )
        let parsedAuth = Self.parseAuthFiles(from: authData, now: now)

        async let supportedTask = try? requestJSON(
            base: base,
            path: "/v0/management/quota/providers",
            method: "GET",
            body: nil,
            key: key
        )
        async let usageTask = try? requestJSON(
            base: base,
            path: "/v0/management/usage-queue",
            method: "GET",
            body: nil,
            key: key
        )

        let supportedProviders = Self.parseSupportedProviders(from: await supportedTask)
        let (proxyRequests, proxyTokens) = Self.parseUsageSummary(from: await usageTask)

        var enriched = parsedAuth.map(\.account)
        await withTaskGroup(of: (Int, CLIProxyAccountLimit).self) { group in
            for (index, item) in parsedAuth.enumerated() {
                group.addTask {
                    let updated = await self.enrichAccount(
                        item,
                        base: base,
                        key: key,
                        supportedProviders: supportedProviders,
                        now: now
                    )
                    return (index, updated)
                }
            }
            for await (index, updated) in group {
                enriched[index] = updated
            }
        }

        enriched.sort { lhs, rhs in
            if lhs.provider != rhs.provider {
                return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        return CLIProxySnapshot(
            fetchedAt: now,
            baseURL: base.absoluteString,
            accounts: enriched,
            proxyRequests: proxyRequests,
            proxyTokens: proxyTokens
        )
    }

    private func enrichAccount(
        _ parsed: ParsedAuthAccount,
        base: URL,
        key: String,
        supportedProviders: Set<String>,
        now: Date
    ) async -> CLIProxyAccountLimit {
        var windows = parsed.account.windows
        var plan = parsed.account.plan
        var quotaError = parsed.account.quotaError

        let authIndex = parsed.account.authIndex
        let normalizedProvider = parsed.rawProvider.lowercased()
        let canFetchBuiltInQuota = authIndex != nil && (
            parsed.supportsQuota || supportedProviders.contains(normalizedProvider)
        )

        if canFetchBuiltInQuota, let authIndex {
            var payload: [String: Any] = ["auth_index": authIndex]
            if !parsed.account.rawName.isEmpty {
                payload["name"] = parsed.account.rawName
            }
            if let quotaData = try? await requestJSON(
                base: base,
                path: "/v0/management/quota/fetch",
                method: "POST",
                body: payload,
                key: key
            ) {
                let fetched = Self.parseQuotaFetchResponse(data: quotaData, now: now)
                if !fetched.windows.isEmpty {
                    windows = fetched.windows
                    quotaError = nil
                }
                if let fetchedPlan = fetched.plan, !fetchedPlan.isEmpty {
                    plan = fetchedPlan
                }
                if windows.isEmpty, let msg = fetched.errorMessage {
                    quotaError = msg
                }
            }
        }

        if parsed.account.status != .disabled,
           let authIndex,
           !canFetchBuiltInQuota || windows.isEmpty,
           let fallback = await fetchUpstreamFallback(
               rawProvider: normalizedProvider,
               authIndex: authIndex,
               chatgptAccountID: parsed.chatgptAccountID,
               base: base,
               key: key,
               now: now
           ) {
            if !fallback.windows.isEmpty {
                windows = fallback.windows
                quotaError = nil
            }
            if let fallbackPlan = fallback.plan, !fallbackPlan.isEmpty {
                plan = fallbackPlan
            }
            if windows.isEmpty, let err = fallback.errorMessage {
                quotaError = err
            }
        }

        return CLIProxyAccountLimit(
            id: parsed.account.id,
            authIndex: parsed.account.authIndex,
            rawName: parsed.account.rawName,
            displayName: parsed.account.displayName,
            provider: parsed.account.provider,
            plan: plan,
            status: parsed.account.status,
            windows: windows,
            quotaError: quotaError
        )
    }

    private func fetchUpstreamFallback(
        rawProvider: String,
        authIndex: String,
        chatgptAccountID: String?,
        base: URL,
        key: String,
        now: Date
    ) async -> ParsedQuotaDetails? {
        if rawProvider.contains("claude") || rawProvider.contains("anthropic") {
            let body: [String: Any] = [
                "auth_index": authIndex,
                "method": "GET",
                "url": "https://api.anthropic.com/api/oauth/usage",
                "header": [
                    "Authorization": "Bearer $TOKEN$",
                    "anthropic-beta": "oauth-2025-04-20",
                    "Accept": "application/json",
                ],
            ]
            guard let data = try? await requestJSON(
                base: base,
                path: "/v0/management/api-call",
                method: "POST",
                body: body,
                key: key
            ) else { return nil }
            return Self.parseAnthropicOAuthUsage(envelopeData: data, now: now)
        }

        if rawProvider.contains("codex") || rawProvider.contains("openai") {
            var headers: [String: String] = [
                "Authorization": "Bearer $TOKEN$",
                "Accept": "application/json",
            ]
            if let chatgptAccountID, !chatgptAccountID.isEmpty {
                headers["Chatgpt-Account-Id"] = chatgptAccountID
            }
            let body: [String: Any] = [
                "auth_index": authIndex,
                "method": "GET",
                "url": "https://chatgpt.com/backend-api/wham/usage",
                "header": headers,
            ]
            guard let data = try? await requestJSON(
                base: base,
                path: "/v0/management/api-call",
                method: "POST",
                body: body,
                key: key
            ) else { return nil }
            return Self.parseCodexWhamUsage(envelopeData: data, now: now)
        }

        if rawProvider.contains("antigravity") {
            let body: [String: Any] = [
                "auth_index": authIndex,
                "method": "POST",
                "url": "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels",
                "header": [
                    "Authorization": "Bearer $TOKEN$",
                    "Content-Type": "application/json",
                    "User-Agent": "antigravity/1.15.8 darwin/arm64",
                ],
                "data": "{}",
            ]
            guard let data = try? await requestJSON(
                base: base,
                path: "/v0/management/api-call",
                method: "POST",
                body: body,
                key: key
            ) else { return nil }
            return Self.parseAntigravityModels(envelopeData: data, now: now)
        }

        return nil
    }

    private func requestJSON(
        base: URL,
        path: String,
        method: String,
        body: [String: Any]?,
        key: String
    ) async throws -> Data {
        let trimmedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let url = base.appendingPathComponent(trimmedPath)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(key, forHTTPHeaderField: "X-Management-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(request)
        } catch {
            throw CLIProxyError.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw CLIProxyError.unexpectedResponse
        }
        if http.statusCode == 401 {
            throw CLIProxyError.unauthorized
        }
        if http.statusCode == 403 {
            if let message = Self.extractErrorMessage(from: data) {
                throw CLIProxyError.unreachable(message)
            }
            throw CLIProxyError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = Self.extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw CLIProxyError.unreachable(detail)
        }
        return data
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = stringValue(root["error"]) ?? stringValue(root["message"])
        else { return nil }
        return message
    }

    // MARK: - Parsers

    struct ParsedAuthAccount: Sendable {
        let rawProvider: String
        let supportsQuota: Bool
        let chatgptAccountID: String?
        let account: CLIProxyAccountLimit
    }

    struct ParsedQuotaDetails: Sendable {
        let windows: [CLIProxyLimitWindow]
        let plan: String?
        let errorMessage: String?
    }

    static func parseAuthFiles(from data: Data, now: Date = Date()) -> [ParsedAuthAccount] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let dict = root as? [String: Any] {
            rows = (dict["files"] as? [[String: Any]])
                ?? (dict["credentials"] as? [[String: Any]])
                ?? (dict["entries"] as? [[String: Any]])
                ?? []
        } else if let array = root as? [[String: Any]] {
            rows = array
        } else {
            return []
        }

        return rows.compactMap { row in
            let rawName = stringValue(row["name"]) ?? stringValue(row["id"]) ?? ""
            let rawProvider = stringValue(row["provider"]) ?? stringValue(row["type"]) ?? "unknown"
            let authIndex = stringValue(row["auth_index"]) ?? stringValue(row["AuthIndex"])
            let id = authIndex ?? (!rawName.isEmpty ? rawName : UUID().uuidString)

            let email = stringValue(row["email"])
            let accountField = stringValue(row["account"])
            let label = stringValue(row["label"])
            let displayCandidate = label ?? email ?? accountField ?? cleanedFileName(rawName)
            let displayName = displayCandidate.isEmpty ? canonicalProvider(rawProvider) : displayCandidate

            let disabled = boolValue(row["disabled"]) ?? false
            let unavailable = boolValue(row["unavailable"]) ?? false
            let statusStr = stringValue(row["status"])?.lowercased() ?? ""
            let statusMsg = stringValue(row["status_message"]) ?? stringValue(row["message"])

            let status: CLIProxyAccountStatus
            if disabled {
                status = .disabled
            } else if statusStr == "cooldown" || statusStr == "rate_limited" || (statusMsg?.lowercased().contains("quota") ?? false) || (statusMsg?.lowercased().contains("rate") ?? false) {
                status = .coolingDown(statusMsg)
            } else if unavailable || statusStr == "error" || statusStr == "unavailable" {
                status = .unavailable(statusMsg)
            } else {
                status = .active
            }

            let idToken = row["id_token"] as? [String: Any]
            let plan = stringValue(row["chatgpt_plan_type"])
                ?? stringValue(row["plan_type"])
                ?? stringValue(row["tier_name"])
                ?? stringValue(row["plan"])
                ?? idToken.flatMap { stringValue($0["plan_type"]) }
            let chatgptAccountID = stringValue(row["chatgpt_account_id"])
                ?? idToken.flatMap { stringValue($0["chatgpt_account_id"]) }

            let supportsQuota = boolValue(row["supports_quota"]) ?? false
            let passive = extractQuotaWindows(from: row, now: now)

            return ParsedAuthAccount(
                rawProvider: rawProvider,
                supportsQuota: supportsQuota,
                chatgptAccountID: chatgptAccountID,
                account: CLIProxyAccountLimit(
                    id: id,
                    authIndex: authIndex,
                    rawName: rawName,
                    displayName: displayName,
                    provider: canonicalProvider(rawProvider),
                    plan: plan,
                    status: status,
                    windows: passive.windows,
                    quotaError: passive.errorMessage
                )
            )
        }
    }

    static func parseSupportedProviders(from data: Data?) -> Set<String> {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let list = (root["providers"] as? [String])
            ?? (root["supported_providers"] as? [String])
            ?? []
        return Set(list.map { $0.lowercased() })
    }

    static func parseUsageSummary(from data: Data?) -> (requests: Int?, tokens: Int?) {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        let reqs = intValue(root["total_requests"]) ?? intValue(root["requests"])
        let toks = intValue(root["total_tokens"]) ?? intValue(root["tokens"])
        return (reqs, toks)
    }

    static func parseQuotaFetchResponse(data: Data, now: Date = Date()) -> ParsedQuotaDetails {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: nil)
        }
        let dict = (root["quota"] as? [String: Any]) ?? root
        return extractQuotaWindows(from: dict, now: now)
    }

    private static func extractQuotaWindows(from dict: [String: Any], now: Date) -> ParsedQuotaDetails {
        var windows: [CLIProxyLimitWindow] = []
        var plan: String? = stringValue(dict["plan_type"]) ?? stringValue(dict["tier_name"]) ?? stringValue(dict["plan"])

        if let sub = dict["subscription"] as? [String: Any] {
            plan = plan ?? stringValue(sub["tier_name"]) ?? stringValue(sub["tierName"]) ?? stringValue(sub["plan"])
        }

        // Daily / weekly percent fields exposed by CLIProxyAPI TUI/management payloads
        if let dailyLeft = doubleValue(dict["daily_quota_remaining_percent"]) {
            windows.append(CLIProxyLimitWindow(
                id: "daily",
                label: "Daily",
                remainingFraction: normalizedFraction(dailyLeft),
                resetAt: parseDate(dict["daily_quota_reset_at"]),
                remainingSeconds: nil
            ))
        }
        if let weeklyLeft = doubleValue(dict["weekly_quota_remaining_percent"]) {
            windows.append(CLIProxyLimitWindow(
                id: "weekly",
                label: "Weekly",
                remainingFraction: normalizedFraction(weeklyLeft),
                resetAt: parseDate(dict["weekly_quota_reset_at"]),
                remainingSeconds: nil
            ))
        }

        // Nested `quota` object
        if let nested = dict["quota"] as? [String: Any] {
            let nestedParsed = extractQuotaWindows(from: nested, now: now)
            windows.append(contentsOf: nestedParsed.windows)
            plan = plan ?? nestedParsed.plan
        }

        // `groups` and `buckets` (pluginapi QuotaFetchResponse)
        for arrayKey in ["groups", "buckets"] {
            if let items = dict[arrayKey] as? [[String: Any]] {
                for (idx, item) in items.enumerated() {
                    if let window = parseBucket(item, fallbackID: "\(arrayKey)-\(idx)", now: now) {
                        windows.append(window)
                    }
                }
            }
        }

        // Single-bucket direct fields
        if windows.isEmpty,
           let frac = doubleValue(dict["remaining_fraction"]) ?? doubleValue(dict["remainingFraction"]) {
            let label = stringValue(dict["window"]) ?? stringValue(dict["bucket"]) ?? stringValue(dict["label"]) ?? "Quota"
            windows.append(CLIProxyLimitWindow(
                id: label.lowercased(),
                label: label,
                remainingFraction: normalizedFraction(frac),
                resetAt: parseDate(dict["reset_time"]) ?? parseDate(dict["resetTime"]),
                remainingSeconds: doubleValue(dict["remaining_seconds"])
            ))
        }

        // `model_states` / `model_quotas` / `signals` passive fallback
        if windows.isEmpty, let signals = dict["signals"] as? [String: Any] {
            windows.append(contentsOf: parseSignalWindows(signals, now: now))
        }
        if windows.isEmpty, let modelQuotas = dict["model_quotas"] as? [String: [String: Any]] {
            for (_, entry) in modelQuotas.sorted(by: { $0.key < $1.key }) {
                if let signals = entry["signals"] as? [String: Any] {
                    windows.append(contentsOf: parseSignalWindows(signals, now: now))
                }
                if !windows.isEmpty { break }
            }
        }
        if windows.isEmpty, let modelStates = dict["model_states"] as? [String: [String: Any]] {
            for (modelName, state) in modelStates.sorted(by: { $0.key < $1.key }) {
                if let quota = state["quota"] as? [String: Any],
                   let window = parseBucket(quota, fallbackID: "model-\(modelName)", defaultLabel: modelName, now: now) {
                    windows.append(window)
                }
            }
        }

        // Deduplicate by id preserving order
        var seen: Set<String> = []
        let unique = windows.filter { seen.insert($0.id).inserted }
        let err = stringValue(dict["error"]) ?? stringValue(dict["message"])
        return ParsedQuotaDetails(windows: unique, plan: plan, errorMessage: err)
    }

    private static func parseBucket(
        _ item: [String: Any],
        fallbackID: String,
        defaultLabel: String? = nil,
        now: Date
    ) -> CLIProxyLimitWindow? {
        let label = stringValue(item["label"])
            ?? stringValue(item["display_name"])
            ?? stringValue(item["name"])
            ?? stringValue(item["bucket"])
            ?? stringValue(item["window"])
            ?? stringValue(item["id"])
            ?? defaultLabel
            ?? "Limit"

        let fraction: Double?
        if let rem = doubleValue(item["remaining_fraction"]) ?? doubleValue(item["remainingFraction"]) ?? doubleValue(item["remaining_percent"]) ?? doubleValue(item["remainingPercent"]) {
            fraction = normalizedFraction(rem)
        } else if let used = doubleValue(item["used_percent"]) ?? doubleValue(item["usedPercent"]) ?? doubleValue(item["utilization"]) {
            fraction = max(0, min(1, 1.0 - normalizedFraction(used)))
        } else {
            fraction = nil
        }
        guard let fraction else { return nil }

        let resetAt = parseDate(item["reset_time"]) ?? parseDate(item["resetTime"]) ?? parseDate(item["reset_at"])
        let remainingSeconds = doubleValue(item["remaining_seconds"]) ?? resetAt.map { max(0, $0.timeIntervalSince(now)) }
        let id = (stringValue(item["id"]) ?? label).lowercased()

        return CLIProxyLimitWindow(
            id: id.isEmpty ? fallbackID : id,
            label: label,
            remainingFraction: fraction,
            resetAt: resetAt,
            remainingSeconds: remainingSeconds
        )
    }

    static func parseAnthropicOAuthUsage(envelopeData: Data, now: Date = Date()) -> ParsedQuotaDetails? {
        guard let body = unwrapAPICallBody(envelopeData) else { return nil }
        var windows: [CLIProxyLimitWindow] = []

        let candidates: [(String, String)] = [
            ("five_hour", "5h session"),
            ("seven_day", "7d weekly"),
            ("seven_day_sonnet", "7d Sonnet"),
            ("seven_day_opus", "7d Opus"),
        ]
        for (key, label) in candidates {
            guard let block = body[key] as? [String: Any],
                  let utilization = doubleValue(block["utilization_precise"]) ?? doubleValue(block["utilization"]) else { continue }
            // Anthropic `/api/oauth/usage` always reports percentage 0...100.
            let remaining = max(0, min(1, 1.0 - utilization / 100.0))
            let resetAt = parseDate(block["resets_at"])
            windows.append(CLIProxyLimitWindow(
                id: key,
                label: label,
                remainingFraction: remaining,
                resetAt: resetAt,
                remainingSeconds: resetAt.map { max(0, $0.timeIntervalSince(now)) }
            ))
        }
        return windows.isEmpty ? nil : ParsedQuotaDetails(windows: windows, plan: nil, errorMessage: nil)
    }

    static func parseCodexWhamUsage(envelopeData: Data, now: Date = Date()) -> ParsedQuotaDetails? {
        guard let body = unwrapAPICallBody(envelopeData) else { return nil }
        var windows: [CLIProxyLimitWindow] = []
        let plan = stringValue(body["plan_type"])

        if let rateLimit = body["rate_limit"] as? [String: Any] {
            for (index, key) in ["primary_window", "secondary_window"].enumerated() {
                guard let win = rateLimit[key] as? [String: Any],
                      let used = doubleValue(win["used_percent"]) else { continue }
                let windowSeconds = intValue(win["limit_window_seconds"]) ?? (index == 0 ? 18_000 : 604_800)
                let label = formatWindowDurationLabel(seconds: windowSeconds)
                let resetAt = parseDate(win["reset_at"])
                let resetAfter = doubleValue(win["reset_after_seconds"])
                // Codex `wham/usage` always reports `used_percent` as 0...100.
                windows.append(CLIProxyLimitWindow(
                    id: key,
                    label: label,
                    remainingFraction: max(0, min(1, 1.0 - used / 100.0)),
                    resetAt: resetAt ?? resetAfter.map { now.addingTimeInterval($0) },
                    remainingSeconds: resetAfter ?? resetAt.map { max(0, $0.timeIntervalSince(now)) }
                ))
            }
        }
        return windows.isEmpty && plan == nil ? nil : ParsedQuotaDetails(windows: windows, plan: plan, errorMessage: nil)
    }

    static func parseAntigravityModels(envelopeData: Data, now: Date = Date()) -> ParsedQuotaDetails? {
        guard let body = unwrapAPICallBody(envelopeData),
              let models = body["models"] as? [String: [String: Any]] else { return nil }

        struct PoolState {
            var remainingFraction: Double
            var resetAt: Date?
        }
        var pools: [String: PoolState] = [:]

        for (modelID, info) in models {
            guard let quotaInfo = info["quotaInfo"] as? [String: Any],
                  let rawFraction = doubleValue(quotaInfo["remainingFraction"]) ?? doubleValue(quotaInfo["remaining_fraction"])
            else { continue }
            let fraction = normalizedFraction(rawFraction)
            let resetAt = parseDate(quotaInfo["resetTime"]) ?? parseDate(quotaInfo["reset_time"])

            let lower = modelID.lowercased()
            let pool: String
            if lower.contains("claude") {
                pool = "Claude"
            } else if lower.contains("gemini") && lower.contains("flash") {
                pool = "Gemini Flash"
            } else if lower.contains("gemini") {
                pool = "Gemini"
            } else {
                continue
            }

            if let existing = pools[pool] {
                pools[pool] = PoolState(
                    remainingFraction: min(existing.remainingFraction, fraction),
                    resetAt: existing.resetAt ?? resetAt
                )
            } else {
                pools[pool] = PoolState(remainingFraction: fraction, resetAt: resetAt)
            }
        }

        let ordered = ["Claude", "Gemini", "Gemini Flash"]
        let windows: [CLIProxyLimitWindow] = ordered.compactMap { name in
            guard let state = pools[name] else { return nil }
            return CLIProxyLimitWindow(
                id: "ag-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                label: name,
                remainingFraction: state.remainingFraction,
                resetAt: state.resetAt,
                remainingSeconds: state.resetAt.map { max(0, $0.timeIntervalSince(now)) }
            )
        }
        return windows.isEmpty ? nil : ParsedQuotaDetails(windows: windows, plan: nil, errorMessage: nil)
    }

    private static func parseSignalWindows(_ signals: [String: Any], now: Date) -> [CLIProxyLimitWindow] {
        var windows: [CLIProxyLimitWindow] = []
        if let u5 = doubleValue(signals["Anthropic-Ratelimit-Unified-5h-Utilization"]) {
            let resetAt = parseDate(signals["Anthropic-Ratelimit-Unified-5h-Reset"])
            windows.append(CLIProxyLimitWindow(
                id: "five_hour",
                label: "5h session",
                remainingFraction: max(0, min(1, 1.0 - normalizedFraction(u5))),
                resetAt: resetAt,
                remainingSeconds: resetAt.map { max(0, $0.timeIntervalSince(now)) }
            ))
        }
        if let u7 = doubleValue(signals["Anthropic-Ratelimit-Unified-7d-Utilization"]) {
            let resetAt = parseDate(signals["Anthropic-Ratelimit-Unified-7d-Reset"])
            windows.append(CLIProxyLimitWindow(
                id: "seven_day",
                label: "7d weekly",
                remainingFraction: max(0, min(1, 1.0 - normalizedFraction(u7))),
                resetAt: resetAt,
                remainingSeconds: resetAt.map { max(0, $0.timeIntervalSince(now)) }
            ))
        }
        return windows
    }

    private static func unwrapAPICallBody(_ data: Data) -> [String: Any]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let statusCode = intValue(root["status_code"]), !(200..<300).contains(statusCode) {
            return nil
        }
        if let bodyDict = root["body"] as? [String: Any] {
            return bodyDict
        }
        if let bodyStr = root["body"] as? String,
           let bodyData = bodyStr.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
            return parsed
        }
        return root
    }

    private static func formatWindowDurationLabel(seconds: Int) -> String {
        if seconds >= 86_400 {
            let days = seconds / 86_400
            return "\(days)d limit"
        }
        if seconds >= 3_600 {
            let hours = seconds / 3_600
            return "\(hours)h session"
        }
        return "\(max(1, seconds / 60))m window"
    }

    static func canonicalProvider(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("claude") || lower.contains("anthropic") { return "Claude" }
        if lower.contains("codex") { return "Codex" }
        if lower.contains("antigravity") { return "Antigravity" }
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("devin") { return "Devin" }
        if lower.contains("kimi") { return "Kimi" }
        if lower.contains("xai") || lower.contains("grok") { return "xAI" }
        if lower.contains("qwen") { return "Qwen" }
        return raw.capitalized
    }

    private static func cleanedFileName(_ name: String) -> String {
        var s = name
        if s.hasSuffix(".json") { s.removeLast(5) }
        for prefix in ["claude-", "codex-", "antigravity-", "gemini-", "devin-"] where s.lowercased().hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        return s
    }

    private static func normalizedFraction(_ value: Double) -> Double {
        let scaled = value > 1.0 ? (value / 100.0) : value
        return max(0, min(1, scaled))
    }

    private static func stringValue(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        if let str = raw as? String, !str.isEmpty {
            return FastISO8601.parse(str)
        }
        if let num = doubleValue(raw), num > 0 {
            // Unix timestamp in seconds or milliseconds
            return Date(timeIntervalSince1970: num > 10_000_000_000 ? (num / 1000.0) : num)
        }
        return nil
    }
}

/// Observable store connecting Settings › Usage to CLIProxyAPI via Keychain.
@MainActor
final class CLIProxyStore: ObservableObject {
    static let shared = CLIProxyStore()

    @Published var baseURL: String {
        didSet {
            UserDefaults.droppy.set(baseURL, forKey: CLIProxySettings.baseURLKey)
        }
    }
    @Published private(set) var hasKey: Bool
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var snapshot: CLIProxySnapshot?

    private let client: CLIProxyClient
    private let keychainLoad: () -> String?
    private let keychainSave: (String) -> Bool
    private let keychainClear: () -> Void

    init(
        client: CLIProxyClient = .shared,
        keychainLoad: @escaping () -> String? = { CLIProxyKeychain.load() },
        keychainSave: @escaping (String) -> Bool = { CLIProxyKeychain.save($0) },
        keychainClear: @escaping () -> Void = { CLIProxyKeychain.clear() }
    ) {
        self.client = client
        self.keychainLoad = keychainLoad
        self.keychainSave = keychainSave
        self.keychainClear = keychainClear
        self.baseURL = UserDefaults.droppy.string(forKey: CLIProxySettings.baseURLKey)
            ?? CLIProxySettings.defaultBaseURL
        // Never read the keychain here: a SecItemCopyMatching round-trip can
        // block on securityd (or an access prompt when the item was written by
        // a differently signed copy), and `shared` is first touched while the
        // pill renders on the main thread. `refreshIfConfigured` establishes
        // key state lazily and off the main thread.
        self.hasKey = false
    }

    static func preview(snapshot: CLIProxySnapshot) -> CLIProxyStore {
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { "preview" },
            keychainSave: { _ in true },
            keychainClear: {}
        )
        store.snapshot = snapshot
        store.hasKey = true
        return store
    }

    /// Keychain reads run off the caller's thread: a synchronous
    /// SecItemCopyMatching can block on securityd and stall the main run loop.
    private func loadKeyOffThread() async -> String? {
        let load = keychainLoad
        return await Task.detached(priority: .userInitiated) { load() }.value
    }

    func refreshIfConfigured() async {
        let key = await loadKeyOffThread()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            snapshot = nil
            errorMessage = nil
            return
        }
        await performFetch(url: baseURL, key: key, saveOnSuccess: false)
    }

    @discardableResult
    func connect(baseURL targetURL: String, managementKey rawKey: String) async -> Bool {
        baseURL = targetURL
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = CLIProxyError.missingKey.localizedDescription
            return false
        }
        return await performFetch(url: targetURL, key: trimmed, saveOnSuccess: true)
    }

    func disconnect() {
        keychainClear()
        hasKey = false
        snapshot = nil
        errorMessage = nil
    }

    @discardableResult
    private func performFetch(url: String, key: String, saveOnSuccess: Bool) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await client.fetch(baseURL: url, managementKey: key)
            if saveOnSuccess {
                _ = keychainSave(key)
                hasKey = true
            }
            snapshot = result
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

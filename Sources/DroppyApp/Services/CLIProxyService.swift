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

struct CLIProxyLimitWindow: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let label: String
    /// Remaining share from 0.0 (exhausted) to 1.0 (full).
    let remainingFraction: Double
    let resetAt: Date?
    let remainingSeconds: TimeInterval?

    var remainingPercent: Int {
        Int((max(0, min(1, remainingFraction)) * 100).rounded())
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
        let total = Int(max(0, seconds).rounded(.up))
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
            // Upstream OAuth token refreshes + quota API calls through CLIProxyAPI
            // can take 6–12s on cold tokens; keep high concurrency with generous
            // upstream timeouts while streaming each account as soon as it lands.
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 25
            config.httpMaximumConnectionsPerHost = 24
            config.waitsForConnectivity = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
            config.httpCookieAcceptPolicy = .never
            config.httpShouldSetCookies = false
            config.httpShouldUsePipelining = true
            let session = URLSession(configuration: config)
            self.transport = { request in
                try await session.data(for: request)
            }
        }
    }

    func fetch(
        baseURL rawBaseURL: String,
        managementKey rawKey: String,
        now: Date = Date(),
        progressLimit: Int? = nil,
        onUpdate: (@Sendable (CLIProxySnapshot, Set<String>) async -> Void)? = nil
    ) async throws -> CLIProxySnapshot {
        guard let base = CLIProxySettings.normalizedBaseURL(rawBaseURL) else {
            throw CLIProxyError.invalidURL
        }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CLIProxyError.missingKey
        }

        // Fire all three bootstrap requests in parallel; optional localhost probes
        // use a tight 1.5s cap so they can never stall account enrichment.
        async let authTask = requestJSON(
            base: base,
            path: "/v0/management/auth-files",
            method: "GET",
            body: nil,
            key: key,
            timeoutOverride: 8
        )
        async let supportedTask = try? requestJSON(
            base: base,
            path: "/v0/management/quota/providers",
            method: "GET",
            body: nil,
            key: key,
            timeoutOverride: 1.5
        )
        async let usageTask = try? requestJSON(
            base: base,
            path: "/v0/management/usage-queue",
            method: "GET",
            body: nil,
            key: key,
            timeoutOverride: 1.5
        )

        let authData = try await authTask
        let parsedAuth = Self.parseAuthFiles(from: authData, now: now).sorted { lhs, rhs in
            Self.canonicalOrder(lhs.account, rhs.account)
        }
        let supportedProviders = Self.parseSupportedProviders(from: await supportedTask)

        var enriched = parsedAuth.map(\.account)
        let enrichableIndices = parsedAuth.enumerated().compactMap { index, item -> Int? in
            Self.needsRemoteQuotaFetch(item, supportedProviders: supportedProviders) ? index : nil
        }
        var pendingIDs = Set(enrichableIndices.map { enriched[$0].id })

        if let onUpdate {
            let initial = CLIProxySnapshot(
                fetchedAt: now,
                baseURL: base.absoluteString,
                accounts: enriched,
                proxyRequests: nil,
                proxyTokens: nil
            )
            await onUpdate(initial, pendingIDs)
        }

        if !enrichableIndices.isEmpty {
            // Bound the sweep: one click must never open an upstream call for
            // every account at once. Three at a time, refilled as each lands,
            // so `onUpdate` still streams results in completion order while
            // the final array keeps the canonical account order.
            let work = enrichableIndices.map { ($0, parsedAuth[$0]) }
            // Each published array forces a copy on the next completion.
            // UI sweeps opt into bounded batches. Other callers still get
            // every completion, and the final batch always drains pending IDs.
            let step = progressLimit.map { (work.count - 1) / max(1, $0) + 1 } ?? 1
            let enrich: @Sendable (Int, ParsedAuthAccount) async -> (Int, CLIProxyAccountLimit) = { index, item in
                let updated = await self.enrichAccount(
                    item,
                    base: base,
                    key: key,
                    supportedProviders: supportedProviders,
                    now: now
                )
                return (index, updated)
            }
            await withTaskGroup(of: (Int, CLIProxyAccountLimit).self) { group in
                var next = 0
                let initialCount = min(Self.maxConcurrentQuotaEnrichment, work.count)
                while next < initialCount {
                    let (index, item) = work[next]
                    next += 1
                    group.addTask { await enrich(index, item) }
                }
                var completed = 0
                for await (index, updated) in group {
                    enriched[index] = updated
                    pendingIDs.remove(updated.id)
                    completed += 1
                    if let onUpdate, completed.isMultiple(of: step) || completed == work.count {
                        let partial = CLIProxySnapshot(
                            fetchedAt: now,
                            baseURL: base.absoluteString,
                            accounts: enriched,
                            proxyRequests: nil,
                            proxyTokens: nil
                        )
                        await onUpdate(partial, pendingIDs)
                    }
                    if next < work.count {
                        let (nextIndex, nextItem) = work[next]
                        next += 1
                        group.addTask { await enrich(nextIndex, nextItem) }
                    }
                }
            }
        }

        let (proxyRequests, proxyTokens) = Self.parseUsageSummary(from: await usageTask)

        return CLIProxySnapshot(
            fetchedAt: now,
            baseURL: base.absoluteString,
            accounts: enriched,
            proxyRequests: proxyRequests,
            proxyTokens: proxyTokens
        )
    }

    private static func canonicalOrder(_ lhs: CLIProxyAccountLimit, _ rhs: CLIProxyAccountLimit) -> Bool {
        if lhs.provider != rhs.provider {
            return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
        }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    /// Upper bound on simultaneous per-account quota enrichment requests.
    static let maxConcurrentQuotaEnrichment = 3

    private static func hasUpstreamFallback(rawProvider: String) -> Bool {
        rawProvider.contains("claude")
            || rawProvider.contains("anthropic")
            || rawProvider.contains("codex")
            || rawProvider.contains("openai")
            || rawProvider.contains("antigravity")
    }

    private static func needsRemoteQuotaFetch(
        _ parsed: ParsedAuthAccount,
        supportedProviders: Set<String>
    ) -> Bool {
        // Only skip explicitly disabled accounts; transiently unavailable or
        // cooling-down accounts can still report valid upstream quota windows.
        if parsed.account.status == .disabled { return false }
        guard parsed.account.authIndex != nil else { return false }
        let normalizedProvider = parsed.rawProvider.lowercased()
        return parsed.supportsQuota
            || supportedProviders.contains(normalizedProvider)
            || hasUpstreamFallback(rawProvider: normalizedProvider)
    }

    /// Decides whether the `/v0/management/api-call` upstream fallback may run
    /// for an account after the built-in quota endpoint was tried.
    ///
    /// - No built-in attempt (provider not supported there): keep the old
    ///   fallback.
    /// - Built-in attempt produced windows: no second call.
    /// - Built-in attempt produced no windows and an explicit throttling error
    ///   (rate limit, cooldown, quota exhausted): do not immediately repeat the
    ///   same account against `/api-call`; the sweep moves on instead.
    /// - Built-in attempt produced no windows and no explicit error (404,
    ///   empty payload, transport failure): keep the old fallback.
    static func shouldFetchUpstreamFallback(
        builtInAttempted: Bool,
        builtInWindows: [CLIProxyLimitWindow],
        builtInErrorMessage: String?
    ) -> Bool {
        guard builtInAttempted else { return true }
        guard builtInWindows.isEmpty else { return false }
        return !isThrottlingQuotaError(builtInErrorMessage)
    }

    /// True when the message explicitly reports throttling rather than a
    /// missing/unsupported quota source. "Quota not supported" must still be
    /// allowed to use the upstream fallback.
    static func isThrottlingQuotaError(_ message: String?) -> Bool {
        guard let raw = message else { return false }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return false }
        let markers = [
            "rate limit", "rate_limit", "ratelimit",
            "too many requests", "429",
            "cooldown", "cool down", "cooling down",
            "quota exceeded", "quota_exceeded",
            "quota exhausted", "quota_exhausted",
            "quota limit", "quota_limit",
            "insufficient quota", "insufficient_quota",
            "usage limit", "usage_limit",
            "limit reached", "limit_reached",
            "resource exhausted", "resource_exhausted",
            "overloaded", "try again later", "retry after",
        ]
        if markers.contains(where: { text.contains($0) }) { return true }
        // A bare "quota" error still means the quota source is unhappy; don't
        // duplicate the same account upstream. Explicitly "not supported"
        // responses are the exception and keep the fallback.
        if text.contains("quota"),
           !text.contains("not supported"),
           !text.contains("unsupported"),
           !text.contains("not available") {
            return true
        }
        return false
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
        var builtInQuotaError: String?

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
            do {
                let quotaData = try await requestJSON(
                    base: base,
                    path: "/v0/management/quota/fetch",
                    method: "POST",
                    body: payload,
                    key: key
                )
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
                    builtInQuotaError = msg
                }
            } catch let error as CLIProxyError {
                // A 429 on this account is recorded as its quota error and the
                // fallback is skipped; the sweep never retries automatically.
                if case .rateLimited = error {
                    let message = error.localizedDescription
                    builtInQuotaError = message
                    if windows.isEmpty { quotaError = message }
                }
            } catch {
                // Transport or decoding failures keep the historical fallback.
            }
        }

        let fallbackAllowed = Self.shouldFetchUpstreamFallback(
            builtInAttempted: canFetchBuiltInQuota,
            builtInWindows: windows,
            builtInErrorMessage: builtInQuotaError
        )

        if parsed.account.status != .disabled,
           let authIndex,
           fallbackAllowed,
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
            do {
                let data = try await requestJSON(
                    base: base,
                    path: "/v0/management/api-call",
                    method: "POST",
                    body: body,
                    key: key
                )
                return Self.parseAnthropicOAuthUsage(envelopeData: data, now: now)
                    ?? Self.extractAPICallErrorDetails(from: data)
            } catch {
                return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: error.localizedDescription)
            }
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
            do {
                let data = try await requestJSON(
                    base: base,
                    path: "/v0/management/api-call",
                    method: "POST",
                    body: body,
                    key: key
                )
                return Self.parseCodexWhamUsage(envelopeData: data, now: now)
                    ?? Self.extractAPICallErrorDetails(from: data)
            } catch {
                return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: error.localizedDescription)
            }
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
            do {
                let data = try await requestJSON(
                    base: base,
                    path: "/v0/management/api-call",
                    method: "POST",
                    body: body,
                    key: key
                )
                return Self.parseAntigravityModels(envelopeData: data, now: now)
                    ?? Self.extractAPICallErrorDetails(from: data)
            } catch {
                return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: error.localizedDescription)
            }
        }

        return nil
    }

    private func requestJSON(
        base: URL,
        path: String,
        method: String,
        body: [String: Any]?,
        key: String,
        timeoutOverride: TimeInterval? = nil
    ) async throws -> Data {
        let trimmedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let url = base.appendingPathComponent(trimmedPath)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeoutOverride {
            request.timeoutInterval = timeoutOverride
        }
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
        if http.statusCode == 429 {
            throw CLIProxyError.rateLimited(
                retryAfter: Self.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = Self.extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw CLIProxyError.unreachable(detail)
        }
        return data
    }

    /// Parses `Retry-After` as delta-seconds or an HTTP-date (IMF-fixdate,
    /// RFC 850, or asctime). Returns nil when absent or unparseable; the caller
    /// never retries on its own either way.
    static func parseRetryAfter(_ raw: String?, now: Date = Date()) -> TimeInterval? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let seconds = Double(text), seconds.isFinite {
            return max(0, seconds)
        }
        for format in [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return max(0, date.timeIntervalSince(now))
            }
        }
        return nil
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
            let authIndex = stringOrIntValue(row["auth_index"]) ?? stringOrIntValue(row["AuthIndex"])
            let id = authIndex ?? (!rawName.isEmpty ? rawName : UUID().uuidString)

            let email = stringValue(row["email"])
            let accountField = stringValue(row["account"])
            let label = stringValue(row["label"])
            let displayCandidate = label ?? email ?? accountField ?? cleanedFileName(rawName)
            let displayName = displayCandidate.isEmpty ? canonicalProvider(rawProvider) : displayCandidate

            let disabled = boolValue(row["disabled"]) ?? false
            let unavailable = boolValue(row["unavailable"]) ?? false
            let statusStr = stringValue(row["status"])?.lowercased() ?? ""
            let statusMsg = CLIProxyPrivacy.redactedText(stringValue(row["status_message"]) ?? stringValue(row["message"]))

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
        // Pass the root, not only its nested `quota`: the plan is commonly a
        // sibling of the quota object, while extraction already recurses into
        // the nested windows and deduplicates them by id.
        return extractQuotaWindows(from: root, now: now)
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

    private static func extractAPICallErrorDetails(from data: Data) -> ParsedQuotaDetails? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = stringValue(root["error"]) ?? stringValue(root["message"]) {
            return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: err)
        }
        if let statusCode = intValue(root["status_code"]), !(200..<300).contains(statusCode) {
            var detail = "HTTP \(statusCode)"
            if let bodyStr = root["body"] as? String,
               let bodyData = bodyStr.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                if let errDict = parsed["error"] as? [String: Any],
                   let msg = stringValue(errDict["message"]) ?? stringValue(errDict["code"]) {
                    detail = "HTTP \(statusCode) · \(msg)"
                } else if let msg = stringValue(parsed["error"]) ?? stringValue(parsed["message"]) {
                    detail = "HTTP \(statusCode) · \(msg)"
                }
            }
            return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: detail)
        }
        return nil
    }

    private static func stringOrIntValue(_ raw: Any?) -> String? {
        if let str = stringValue(raw) { return str }
        if let num = intValue(raw) { return String(num) }
        return nil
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
            baseURLDefaults.set(baseURL, forKey: CLIProxySettings.baseURLKey)
        }
    }
    @Published private(set) var hasKey: Bool
    @Published private(set) var isLoading = false
    @Published private(set) var loadingAccountIDs: Set<String> = []
    @Published private(set) var totalFetchCount = 0
    @Published private(set) var completedFetchCount = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var snapshot: CLIProxySnapshot?
    /// Local cooldown set when CLIProxyAPI answers HTTP 429. Repeated manual
    /// refreshes are a no-op until this passes; nothing resumes automatically.
    @Published private(set) var retryAfter: Date? = nil

    /// Conservative fallback when a 429 carries no usable `Retry-After`.
    nonisolated static let defaultRateLimitCooldown: TimeInterval = 30

    /// True while a local 429 cooldown blocks explicit refresh presses.
    var isQuotaRefreshCoolingDown: Bool {
        guard let retryAfter else { return false }
        return clock() < retryAfter
    }

    /// Retained for API compatibility. Quotas are only fetched when the user
    /// explicitly asks (Refresh / Connect); no path uses this window to poll.
    nonisolated static let defaultFreshnessInterval: TimeInterval = 30

    private let client: CLIProxyClient
    private let keychainLoad: @Sendable () -> String?
    private let keychainSave: @Sendable (String) -> Bool
    private let keychainClear: @Sendable () -> Void
    private let cacheDefaults: UserDefaults?
    private let baseURLDefaults: UserDefaults
    private let clock: () -> Date
    private var activeFetchTask: Task<Bool, Never>?
    /// Bumped whenever a tracked fetch is cancelled or the store is reset.
    /// Stale tasks compare against it before touching published state.
    private var fetchGeneration: UInt64 = 0
    private var lastSuccessfulFetch: Date?

    init(
        client: CLIProxyClient = .shared,
        keychainLoad: @escaping @Sendable () -> String? = { CLIProxyKeychain.load() },
        keychainSave: @escaping @Sendable (String) -> Bool = { CLIProxyKeychain.save($0) },
        keychainClear: @escaping @Sendable () -> Void = { CLIProxyKeychain.clear() },
        cacheDefaults: UserDefaults? = (AppRuntime.isIsolated || NSClassFromString("XCTestCase") != nil) ? nil : .droppy,
        baseURLDefaults: UserDefaults = .droppy,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.client = client
        self.keychainLoad = keychainLoad
        self.keychainSave = keychainSave
        self.keychainClear = keychainClear
        self.cacheDefaults = cacheDefaults
        self.baseURLDefaults = baseURLDefaults
        self.clock = clock
        self.baseURL = baseURLDefaults.string(forKey: CLIProxySettings.baseURLKey)
            ?? CLIProxySettings.defaultBaseURL
        // Never touch securityd from init: the shared store is first reached
        // while the island renders. A restored snapshot is itself evidence
        // that a key was present when it was written; the next explicit sync
        // or refresh reconciles the live Keychain state lazily.
        if let data = cacheDefaults?.data(forKey: CLIProxySettings.cachedSnapshotKey),
           let cached = try? JSONDecoder().decode(CLIProxySnapshot.self, from: data) {
            self.snapshot = cached
            self.hasKey = true
        } else {
            self.hasKey = false
        }
    }

    /// Re-checks whether a management key exists in Keychain without making
    /// any network request. Tests use this synchronous form with an in-memory
    /// closure; interactive surfaces use `syncKeyStatusOffMain` so securityd
    /// can never stall their first frame.
    func syncKeyStatus() {
        applyKeyPresence(keychainLoad() != nil)
    }

    /// Interactive keychain reconciliation. The Security framework read is
    /// performed off the main actor; only the small published-state update
    /// returns here.
    func syncKeyStatusOffMain() async {
        let load = keychainLoad
        let present = await Task.detached(priority: .userInitiated) { load() != nil }.value
        applyKeyPresence(present)
    }

    private func applyKeyPresence(_ keyPresent: Bool) {
        hasKey = keyPresent
        if !keyPresent {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            retryAfter = nil
            lastSuccessfulFetch = nil
        }
    }

    static func preview(snapshot: CLIProxySnapshot?, hasKey: Bool = true,
                        loading: Bool = false, error: CLIProxyError? = nil) -> CLIProxyStore {
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { "preview" },
            keychainSave: { _ in true },
            keychainClear: {},
            cacheDefaults: nil
        )
        store.snapshot = snapshot
        store.hasKey = hasKey
        store.isLoading = loading
        store.errorMessage = error?.localizedDescription
        return store
    }

    /// Reconciles Keychain state and joins an in-flight fetch without starting
    /// one. Automatic quota refreshes are deliberately disabled: the owner
    /// asked for fetches only when Refresh or Connect is pressed.
    func refreshIfNeeded(maxAge: TimeInterval = CLIProxyStore.defaultFreshnessInterval, now: Date = Date()) async {
        let key = await loadKeyOffMain()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            retryAfter = nil
            lastSuccessfulFetch = nil
            return
        }
        _ = maxAge
        _ = now
        if let existing = activeFetchTask {
            _ = await existing.value
        }
    }

    /// The only refresh entry point that may start a request. `force: false`
    /// keeps the old API shape but never fetches on its own.
    func refreshIfConfigured(force: Bool = true) async {
        if !force {
            await refreshIfNeeded()
            return
        }
        // A local 429 cooldown makes every press a no-op: no request, no state
        // changes, and no automatic sweep when the date passes.
        if isQuotaRefreshCoolingDown { return }
        retryAfter = nil
        let key = await loadKeyOffMain()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            lastSuccessfulFetch = nil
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
        // Connect is explicit: a new key or target bypasses the old cooldown.
        retryAfter = nil
        return await performFetch(url: targetURL, key: trimmed, saveOnSuccess: true)
    }

    func disconnect() {
        invalidateFetch()
        keychainClear()
        cacheDefaults?.removeObject(forKey: CLIProxySettings.cachedSnapshotKey)
        hasKey = false
        isLoading = false
        loadingAccountIDs = []
        totalFetchCount = 0
        completedFetchCount = 0
        snapshot = nil
        errorMessage = nil
        retryAfter = nil
        lastSuccessfulFetch = nil
    }

    /// Cancels and forgets the tracked fetch. Bumping the generation is what
    /// stops a cancelled transport, which may ignore cancellation, from
    /// writing stale loading/error/snapshot state later.
    private func invalidateFetch() {
        fetchGeneration &+= 1
        activeFetchTask?.cancel()
        activeFetchTask = nil
    }

    /// Keychain lookups can block on securityd; explicit refreshes are async,
    /// so they must pay that cost off the island's main actor.
    private func loadKeyOffMain() async -> String? {
        let load = keychainLoad
        return await Task.detached(priority: .userInitiated) { load() }.value
    }

    @discardableResult
    private func performFetch(url: String, key: String, saveOnSuccess: Bool) async -> Bool {
        // Non-connect refreshes are single-flight: join whatever is running.
        if !saveOnSuccess, let existing = activeFetchTask {
            return await existing.value
        }
        // Connect is user-initiated and may replace an in-flight sweep, but it
        // leaves exactly one tracked task behind.
        if saveOnSuccess {
            invalidateFetch()
        }
        let generation = fetchGeneration

        let previousAccountsByID: [String: CLIProxyAccountLimit] = Dictionary(
            uniqueKeysWithValues: (snapshot?.accounts ?? []).map { ($0.id, $0) }
        )

        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            guard self.fetchGeneration == generation else { return false }
            self.isLoading = true
            self.errorMessage = nil
            self.totalFetchCount = 0
            self.completedFetchCount = 0
            self.loadingAccountIDs = []
            defer {
                if self.fetchGeneration == generation {
                    self.isLoading = false
                    self.loadingAccountIDs = []
                    self.activeFetchTask = nil
                }
            }

            do {
                let result = try await self.client.fetch(
                    baseURL: url,
                    managementKey: key,
                    progressLimit: 24,
                    onUpdate: { partial, pendingIDs in
                        await self.applyProgressiveUpdate(
                            partial: partial,
                            pendingIDs: pendingIDs,
                            previousByID: previousAccountsByID,
                            generation: generation
                        )
                    }
                )
                guard !Task.isCancelled, self.fetchGeneration == generation else { return false }
                if saveOnSuccess {
                    _ = self.keychainSave(key)
                    self.hasKey = true
                }
                self.snapshot = result
                self.loadingAccountIDs = []
                self.completedFetchCount = self.totalFetchCount
                self.retryAfter = nil
                self.lastSuccessfulFetch = Date()
                if let encoded = try? JSONEncoder().encode(result) {
                    self.cacheDefaults?.set(encoded, forKey: CLIProxySettings.cachedSnapshotKey)
                }
                return true
            } catch {
                guard !Task.isCancelled, self.fetchGeneration == generation else { return false }
                // Keep the last good snapshot visible; only the message changes.
                self.errorMessage = error.localizedDescription
                if let proxyError = error as? CLIProxyError,
                   case .rateLimited(let serverDelay) = proxyError {
                    let delay = serverDelay ?? Self.defaultRateLimitCooldown
                    self.retryAfter = self.clock().addingTimeInterval(delay)
                }
                return false
            }
        }
        activeFetchTask = task
        return await task.value
    }

    private func applyProgressiveUpdate(
        partial: CLIProxySnapshot,
        pendingIDs: Set<String>,
        previousByID: [String: CLIProxyAccountLimit],
        generation: UInt64
    ) {
        guard fetchGeneration == generation, !Task.isCancelled else { return }
        if totalFetchCount == 0 && !pendingIDs.isEmpty {
            totalFetchCount = pendingIDs.count
        }
        if totalFetchCount > 0 {
            completedFetchCount = max(0, totalFetchCount - pendingIDs.count)
        }
        let merged = Self.mergingPendingWindows(
            partial: partial,
            pendingIDs: pendingIDs,
            previousByID: previousByID
        )
        snapshot = merged
        loadingAccountIDs = pendingIDs
    }

    /// Keeps previously loaded quota bars visible for accounts still awaiting a
    /// fresh upstream reply so clicking Refresh updates smoothly in place.
    private static func mergingPendingWindows(
        partial: CLIProxySnapshot,
        pendingIDs: Set<String>,
        previousByID: [String: CLIProxyAccountLimit]
    ) -> CLIProxySnapshot {
        guard !pendingIDs.isEmpty, !previousByID.isEmpty else { return partial }
        let mergedAccounts = partial.accounts.map { account -> CLIProxyAccountLimit in
            guard pendingIDs.contains(account.id),
                  account.windows.isEmpty,
                  let prior = previousByID[account.id],
                  !prior.windows.isEmpty
            else {
                return account
            }
            return CLIProxyAccountLimit(
                id: account.id,
                authIndex: account.authIndex,
                rawName: account.rawName,
                displayName: account.displayName,
                provider: account.provider,
                plan: account.plan ?? prior.plan,
                status: account.status,
                windows: prior.windows,
                quotaError: account.quotaError
            )
        }
        return CLIProxySnapshot(
            fetchedAt: partial.fetchedAt,
            baseURL: partial.baseURL,
            accounts: mergedAccounts,
            proxyRequests: partial.proxyRequests,
            proxyTokens: partial.proxyTokens
        )
    }
}

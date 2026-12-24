import Foundation
import os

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

    func requestJSON(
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

    private static let retryAfterFormattersLock: OSAllocatedUnfairLock<[DateFormatter]> = {
        let gmt = TimeZone(identifier: "GMT")
        let posix = Locale(identifier: "en_US_POSIX")
        let formatters = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ].map { format -> DateFormatter in
            let formatter = DateFormatter()
            formatter.locale = posix
            formatter.timeZone = gmt
            formatter.dateFormat = format
            return formatter
        }
        return OSAllocatedUnfairLock(initialState: formatters)
    }()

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
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return retryAfterFormattersLock.withLock { formatters in
            for formatter in formatters {
                if let date = formatter.date(from: normalized) {
                    return max(0, date.timeIntervalSince(now))
                }
            }
            return nil
        }
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = stringValue(root["error"]) ?? stringValue(root["message"])
        else { return nil }
        return message
    }

}

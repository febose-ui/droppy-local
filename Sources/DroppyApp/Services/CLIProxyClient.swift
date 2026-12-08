import Foundation
import Security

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
}

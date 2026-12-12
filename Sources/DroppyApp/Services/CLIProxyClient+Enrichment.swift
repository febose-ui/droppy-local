import Foundation

extension CLIProxyClient {
    func enrichAccount(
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


}

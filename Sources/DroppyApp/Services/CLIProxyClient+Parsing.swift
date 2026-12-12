import Foundation

extension CLIProxyClient {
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

}

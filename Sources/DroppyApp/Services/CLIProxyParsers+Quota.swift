import Foundation

extension CLIProxyClient {
    // MARK: - Generic quota payload extraction

    static func parseQuotaFetchResponse(data: Data, now: Date = Date()) -> ParsedQuotaDetails {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ParsedQuotaDetails(windows: [], plan: nil, errorMessage: nil)
        }
        let dict = (root["quota"] as? [String: Any]) ?? root
        let parsed = extractQuotaWindows(from: dict, now: now)
        let outerPlan = stringValue(root["plan_type"]) ?? stringValue(root["tier_name"]) ?? stringValue(root["plan"])
        let outerError = CLIProxyPrivacy.redactedText(stringValue(root["error"]) ?? stringValue(root["message"]))
        return ParsedQuotaDetails(
            windows: parsed.windows,
            plan: parsed.plan ?? outerPlan,
            errorMessage: parsed.errorMessage ?? outerError
        )
    }

    static func extractQuotaWindows(from dict: [String: Any], now: Date) -> ParsedQuotaDetails {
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
        let err = CLIProxyPrivacy.redactedText(stringValue(dict["error"]) ?? stringValue(dict["message"]))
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

}

import Foundation
import Security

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
            let authIndex = stringValue(row["auth_index"]) ?? stringValue(row["AuthIndex"])
            let id = authIndex ?? (!rawName.isEmpty ? rawName : UUID().uuidString)

            let email = stringValue(row["email"])
            let accountField = stringValue(row["account"])
            let label = stringValue(row["label"])
            let displayCandidate = label ?? email ?? accountField ?? cleanedFileName(rawName)
            let displayName = displayCandidate.isEmpty
                ? canonicalProvider(rawProvider)
                : CLIProxyPrivacy.maskedAccountDisplay(displayCandidate)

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

    static func stringValue(_ raw: Any?) -> String? {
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

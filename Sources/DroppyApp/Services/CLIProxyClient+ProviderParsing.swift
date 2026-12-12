import Foundation

extension CLIProxyClient {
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

    static func parseSignalWindows(_ signals: [String: Any], now: Date) -> [CLIProxyLimitWindow] {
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

    static func extractAPICallErrorDetails(from data: Data) -> ParsedQuotaDetails? {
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

    static func stringOrIntValue(_ raw: Any?) -> String? {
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

}

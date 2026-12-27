import Darwin
import Foundation

extension UsageReader {
    // MARK: - JSONL parsers

    private static let claudeUsageBytes: [UInt8] = Array("\"usage\"".utf8)
    private static let claudeCwdBytes: [UInt8] = Array("\"cwd\"".utf8)
    private static let codexTokenBytes: [UInt8] = Array("\"token_count\"".utf8)
    private static let codexSessionBytes: [UInt8] = Array("\"session_meta\"".utf8)
    private static let codexTurnBytes: [UInt8] = Array("\"turn_context\"".utf8)

    /// Maximum JSONL transcript size read into memory (64 MiB).
    static let maxJSONLBytes = 64 * 1024 * 1024

    private static func readBoundedJSONL(at url: URL, maxBytes: Int) -> Data? {
        guard maxBytes > 0,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size <= maxBytes
        else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Streams newline-delimited slices directly over the raw byte buffer
    /// using C `memchr` with zero intermediate `Data` copies.
    private static func forEachLine(in data: Data, _ body: (UnsafeRawPointer, Int) -> Void) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let total = raw.count
            var offset = 0
            while offset < total {
                let ptr = base.advanced(by: offset)
                let remaining = total - offset
                let length: Int
                if let nl = memchr(ptr, 0x0A, remaining) {
                    length = ptr.distance(to: UnsafeRawPointer(nl))
                } else {
                    length = remaining
                }
                if length > 0 {
                    body(ptr, length)
                }
                offset += length + 1
            }
        }
    }

    @inline(__always)
    private static func bytesContain(_ haystack: UnsafeRawPointer, count: Int, needle: [UInt8]) -> Bool {
        guard count >= needle.count else { return false }
        return needle.withUnsafeBytes { raw in
            guard let needlePtr = raw.baseAddress else { return false }
            return memmem(haystack, count, needlePtr, raw.count) != nil
        }
    }

    @inline(__always)
    private static func parseJSONObject(at ptr: UnsafeRawPointer, count: Int) -> [String: Any]? {
        // Zero-copy view into the live `withUnsafeBytes` buffer; JSONSerialization
        // finishes synchronously before returning so `.none` deallocator is safe.
        let lineData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr), count: count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any]
    }

    static func parseClaudeJSONL(at url: URL, maxBytes: Int = maxJSONLBytes) -> [TokenEvent] {
        guard let data = readBoundedJSONL(at: url, maxBytes: maxBytes) else { return [] }
        let sessionKey = url.deletingPathExtension().lastPathComponent
        var latestCwd: String?

        struct DedupEntry {
            let timestamp: Date
            let model: String
            let projectPath: String?
            let tokens: TokenCounts
        }
        var byMessageID: [String: DedupEntry] = [:]
        var orderedKeys: [String] = []
        var lineIndex = 0

        forEachLine(in: data) { linePtr, lineLen in
            lineIndex += 1
            // Scan the raw byte slice with C `memmem` before parsing JSON so
            // large tool outputs and base64 payloads cost almost nothing.
            let hasUsage = bytesContain(linePtr, count: lineLen, needle: claudeUsageBytes)
            let needsCwd = latestCwd == nil && bytesContain(linePtr, count: lineLen, needle: claudeCwdBytes)
            guard hasUsage || needsCwd else { return }
            guard let json = parseJSONObject(at: linePtr, count: lineLen) else { return }
            if let cwd = json["cwd"] as? String, !cwd.isEmpty {
                latestCwd = cwd
            }
            guard hasUsage,
                  (json["type"] as? String) == "assistant",
                  let message = json["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let timestampStr = json["timestamp"] as? String,
                  let timestamp = FastISO8601.parse(timestampStr)
            else { return }

            let model = (message["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !model.isEmpty, model != "<synthetic>" else { return }

            let tokens = TokenCounts(
                input: max(0, Self.intValue(usage["input_tokens"])),
                cachedRead: max(0, Self.intValue(usage["cache_read_input_tokens"])),
                cacheWrite: max(0, Self.intValue(usage["cache_creation_input_tokens"])),
                output: max(0, Self.intValue(usage["output_tokens"]))
            )
            guard !tokens.isEmpty else { return }

            let messageID = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "\(url.path)#\(lineIndex)"
            if let existing = byMessageID[messageID] {
                if tokens.total >= existing.tokens.total {
                    byMessageID[messageID] = DedupEntry(
                        timestamp: timestamp,
                        model: model,
                        projectPath: latestCwd ?? existing.projectPath,
                        tokens: tokens
                    )
                }
            } else {
                orderedKeys.append(messageID)
                byMessageID[messageID] = DedupEntry(
                    timestamp: timestamp,
                    model: model,
                    projectPath: latestCwd,
                    tokens: tokens
                )
            }
        }

        return orderedKeys.compactMap { key in
            guard let entry = byMessageID[key] else { return nil }
            return TokenEvent(
                timestamp: entry.timestamp,
                sessionKey: sessionKey,
                agent: AgentSession.Tool.claude.rawValue,
                model: entry.model,
                projectPath: entry.projectPath,
                tokens: entry.tokens
            )
        }
    }

    static func parseCodexJSONL(at url: URL, maxBytes: Int = maxJSONLBytes) -> [TokenEvent] {
        guard let data = readBoundedJSONL(at: url, maxBytes: maxBytes) else { return [] }
        let sessionKey = url.deletingPathExtension().lastPathComponent
        var sessionCwd: String?
        var currentModel = "codex"
        var prevInput = 0
        var prevCachedRead = 0
        var prevCacheWrite = 0
        var prevOutput = 0
        var prevTotal = 0
        var events: [TokenEvent] = []

        forEachLine(in: data) { linePtr, lineLen in
            let isToken = bytesContain(linePtr, count: lineLen, needle: codexTokenBytes)
            let isMeta = !isToken && bytesContain(linePtr, count: lineLen, needle: codexSessionBytes)
            let isTurn = !isToken && !isMeta && bytesContain(linePtr, count: lineLen, needle: codexTurnBytes)
            guard isToken || isMeta || isTurn else { return }
            guard let json = parseJSONObject(at: linePtr, count: lineLen),
                  let type = json["type"] as? String,
                  let payload = json["payload"] as? [String: Any]
            else { return }

            switch type {
            case "session_meta":
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    sessionCwd = cwd
                }
            case "turn_context":
                if let model = payload["model"] as? String, !model.isEmpty {
                    currentModel = model
                }
            case "event_msg":
                guard (payload["type"] as? String) == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let totalUsage = info["total_token_usage"] as? [String: Any],
                      let timestampStr = json["timestamp"] as? String,
                      let timestamp = FastISO8601.parse(timestampStr)
                else { return }

                let totInput = max(0, Self.intValue(totalUsage["input_tokens"]))
                let totCached = max(0, Self.intValue(totalUsage["cached_input_tokens"]))
                let totCacheWrite = max(0, Self.intValue(totalUsage["cache_write_input_tokens"]))
                let totOutput = max(0, Self.intValue(totalUsage["output_tokens"]))
                let totTotal = max(0, Self.intValue(totalUsage["total_tokens"]))

                if totTotal < prevTotal || totInput < prevInput || totOutput < prevOutput {
                    prevInput = 0
                    prevCachedRead = 0
                    prevCacheWrite = 0
                    prevOutput = 0
                    prevTotal = 0
                }

                let dInputRaw = max(0, totInput - prevInput)
                let dCached = max(0, totCached - prevCachedRead)
                let dCacheWrite = max(0, totCacheWrite - prevCacheWrite)
                let dOutput = max(0, totOutput - prevOutput)

                guard dInputRaw > 0 || dCached > 0 || dCacheWrite > 0 || dOutput > 0 || totTotal > prevTotal else {
                    return
                }

                // In Codex/OpenAI schemas, `cached_input_tokens` is a subset of `input_tokens`
                // (`input_tokens + output_tokens == total_tokens`). Subtract cached from raw input
                // so uncached + cachedRead + output equals total instead of double-counting cache hits.
                let cachedDelta = min(dCached, dInputRaw)
                let uncachedDelta = max(0, dInputRaw - cachedDelta)
                let (inputPlusOutput, sumOverflow) = totInput.addingReportingOverflow(totOutput)
                let cacheWriteDelta = (!sumOverflow && inputPlusOutput == totTotal) ? 0 : dCacheWrite

                prevInput = totInput
                prevCachedRead = totCached
                prevCacheWrite = totCacheWrite
                prevOutput = totOutput
                prevTotal = totTotal

                let tokens = TokenCounts(
                    input: uncachedDelta,
                    cachedRead: cachedDelta,
                    cacheWrite: cacheWriteDelta,
                    output: dOutput
                )
                guard !tokens.isEmpty else { return }

                events.append(TokenEvent(
                    timestamp: timestamp,
                    sessionKey: sessionKey,
                    agent: AgentSession.Tool.codex.rawValue,
                    model: currentModel,
                    projectPath: sessionCwd,
                    tokens: tokens
                ))
            default:
                break
            }
        }

        return events
    }

    private static func intValue(_ raw: Any?) -> Int {
        if raw is Bool { return 0 }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return 0 }
            let d = n.doubleValue
            guard d.isFinite, d > 0 else { return 0 }
            if d >= Double(Int.max) { return Int.max }
            return n.intValue
        }
        if let i = raw as? Int { return i }
        return 0
    }

}

import Foundation
import Security

/// The user's own Anthropic API key, in the login Keychain. Never logged,
/// never written to preferences, never sent anywhere but api.anthropic.com.
enum AnthropicKey {
    private static let service = "local.febose.droppy.anthropic"
    private static let account = "api-key"

    static var isSet: Bool { read() != nil }

    static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        remove()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let attributes: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                         kSecAttrAccount as String: account, kSecValueData as String: Data(trimmed.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// Turns a request into proposed actions with Claude (Messages API, tool use).
/// Claude only proposes: each `tool_use` block becomes a card you approve.
/// Results of approved reads go back as `tool_result`, and anything Claude
/// proposes from them is shown again before it runs.
struct AskPlanner: Sendable {
    static let model = "claude-opus-5-5"
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    enum Failure: Error, Equatable {
        case noKey
        case http(Int, String)
        case refused
        case unreadable
    }

    struct Reply {
        /// The assistant turn exactly as returned, to send back next time.
        let assistant: [String: Any]
        let actions: [AskAction]
        let text: String
        let stopReason: String
    }

    var key: @Sendable () -> String? = { AnthropicKey.read() }
    var send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    static func system(shortcuts: [String], scripts: [String], now: Date = Date()) -> String {
        """
        You are Ask, the assistant inside Droppy, a macOS notch app. The user typed or said a request. \
        Propose the actions that do it, using only the tools provided, then stop. You never run anything \
        yourself: every tool call you make is shown to the user as a card and runs only if they approve it. \
        Prefer the fewest actions. Use read_browser_tab for "this page", "that page" or "this tab". \
        When a step needs content you haven't read yet (for example saving notes from a page), propose only \
        the read first; you will get its result and can then propose the rest. Write notes out in full, \
        concise, in the user's language. If nothing the tools can do fits, say so in one short sentence and \
        call no tool. Approved shortcuts: \(shortcuts.isEmpty ? "none" : shortcuts.joined(separator: ", ")). \
        Approved scripts: \(scripts.isEmpty ? "none" : scripts.joined(separator: ", ")). Today is \
        \(now.formatted(date: .complete, time: .shortened)).
        """
    }

    /// One Messages API call with the conversation so far.
    func plan(messages: [[String: Any]], shortcuts: [String], scripts: [String]) async throws -> Reply {
        guard let key = key() else { throw Failure.noKey }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 16000,
            // Planning a few actions is light work: low effort keeps it quick.
            "output_config": ["effort": "low"],
            // On a policy decline the API retries on a fallback model in the same call.
            "fallbacks": "default",
            "system": Self.system(shortcuts: shortcuts, scripts: scripts),
            "tools": AskAction.toolDefinitions(shortcuts: shortcuts, scripts: scripts),
            "tool_choice": ["type": "auto"],
            "messages": messages,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable }
        guard status == 200 else {
            let message = (object["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw Failure.http(status, message)
        }
        return try Self.parse(object)
    }

    static func parse(_ object: [String: Any]) throws -> Reply {
        let stop = object["stop_reason"] as? String ?? ""
        if stop == "refusal" { throw Failure.refused }
        let content = object["content"] as? [[String: Any]] ?? []
        let actions = content.filter { $0["type"] as? String == "tool_use" }.compactMap(AskAction.from(toolUse:))
        let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return Reply(assistant: ["role": "assistant", "content": content], actions: actions,
                     text: text.trimmingCharacters(in: .whitespacesAndNewlines), stopReason: stop)
    }
}

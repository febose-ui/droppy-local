import CoreFoundation
import Foundation

/// The notch's approval hook. The lead supplies this: an implementation posts
/// an approval card and calls back once with the decision. No callback (or a
/// late one past the timeout) means "denied".
typealias MCPWriteApproval = @Sendable (@escaping @Sendable (Bool) -> Void) -> Void

/// A decoded JSON-RPC request. `params` holds JSON primitives only.
struct MCPRequest: @unchecked Sendable {
    let id: Int
    let method: String
    let token: String
    let params: [String: Any]
}

enum MCPProtocolError: Error, Equatable {
    case tooLarge
    case malformedJSON
    case notObject
    case invalidVersion
    case invalidID
    case invalidMethod
    case missingToken
    case unexpectedTopLevelKey(String)
    case invalidParams(String)
}

/// A tool's reply. `payload` is the JSON-RPC `result` object; helper constructors
/// keep every tool on the same shape and cap what a client can read at once.
struct MCPToolResult: @unchecked Sendable {
    let payload: [String: Any]
    let isError: Bool

    init(payload: [String: Any], isError: Bool = false) {
        var complete = payload
        complete["isError"] = isError
        self.payload = complete
        self.isError = isError
    }

    static func text(_ message: String) -> MCPToolResult {
        MCPToolResult(payload: ["content": [["type": "text", "text": message]]])
    }

    static func json(_ object: [String: Any], summary: String) -> MCPToolResult {
        MCPToolResult(payload: [
            "content": [["type": "text", "text": summary]],
            "structuredContent": object,
        ])
    }

    static func failure(_ message: String) -> MCPToolResult {
        MCPToolResult(payload: [
            "content": [["type": "text", "text": message]],
            "isError": true,
        ], isError: true)
    }
}

/// Pure JSON-RPC framing and validation. No sockets, no services, no secrets
/// beyond the caller-supplied token it compares.
enum MCPProtocol {
    static let maxRequestBytes = 64 * 1024
    static let methods: Set<String> = ["initialize", "tools/list", "tools/call"]
    private static let topLevelKeys: Set<String> = ["jsonrpc", "id", "method", "params", "token"]

    static func decodeRequest(_ data: Data) throws -> MCPRequest {
        guard data.count <= maxRequestBytes else { throw MCPProtocolError.tooLarge }
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw MCPProtocolError.malformedJSON
        }
        guard let object = raw as? [String: Any] else { throw MCPProtocolError.notObject }
        if let extra = Set(object.keys).subtracting(topLevelKeys).sorted().first {
            throw MCPProtocolError.unexpectedTopLevelKey(extra)
        }
        guard object["jsonrpc"] as? String == "2.0" else { throw MCPProtocolError.invalidVersion }
        guard let id = object["id"] as? Int else { throw MCPProtocolError.invalidID }
        guard let method = object["method"] as? String, methods.contains(method) else {
            throw MCPProtocolError.invalidMethod
        }
        guard let token = object["token"] as? String, !token.isEmpty else {
            throw MCPProtocolError.missingToken
        }
        var params: [String: Any] = [:]
        if let supplied = object["params"] {
            guard let dict = supplied as? [String: Any] else { throw MCPProtocolError.invalidParams("params must be an object") }
            params = dict
        }
        return MCPRequest(id: id, method: method, token: token, params: params)
    }

    static func parseToolCall(_ params: [String: Any]) throws -> (name: String, arguments: [String: Any]) {
        guard let name = params["name"] as? String, !name.isEmpty else {
            throw MCPProtocolError.invalidParams("name must be a non-empty string")
        }
        var arguments: [String: Any] = [:]
        if let supplied = params["arguments"] {
            guard let dict = supplied as? [String: Any] else {
                throw MCPProtocolError.invalidParams("arguments must be an object")
            }
            arguments = dict
        }
        return (name, arguments)
    }

    static func encodeResult(id: Int, result: [String: Any]) -> Data {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func encodeError(id: Int?, code: Int, message: String) -> Data {
        var body: [String: Any] = [
            "jsonrpc": "2.0",
            "error": ["code": code, "message": message],
        ]
        body["id"] = id.map { $0 as Any } ?? NSNull()
        return encode(body)
    }

    private static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{\"jsonrpc\":\"2.0\"}".utf8)
    }

    /// Constant-time comparison of the shared secret. Both sides are UTF-8
    /// bytes; a mismatch never short-circuits.
    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        var diff = a.count ^ b.count
        let count = max(a.count, b.count)
        for index in 0..<count {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            diff |= Int(left ^ right)
        }
        return diff == 0
    }
}

/// Strict argument helpers used by the tool handlers before any write occurs.
enum MCPArguments {
    static func string(_ key: String, in args: [String: Any], maxLength: Int = 200) throws -> String {
        guard let value = args[key] as? String, !value.isEmpty else {
            throw MCPProtocolError.invalidParams("\(key) must be a non-empty string")
        }
        guard value.count <= maxLength else {
            throw MCPProtocolError.invalidParams("\(key) is too long")
        }
        return value
    }

    static func optionalString(_ key: String, in args: [String: Any], maxLength: Int = 80) throws -> String? {
        guard let value = args[key] else { return nil }
        guard let text = value as? String else { throw MCPProtocolError.invalidParams("\(key) must be a string") }
        guard text.count <= maxLength else { throw MCPProtocolError.invalidParams("\(key) is too long") }
        return text
    }

    static func paths(_ key: String, in args: [String: Any], max: Int = 16) throws -> [String] {
        guard let raw = args[key] as? [String], !raw.isEmpty else {
            throw MCPProtocolError.invalidParams("\(key) must be a non-empty array of paths")
        }
        guard raw.count <= max else { throw MCPProtocolError.invalidParams("too many paths") }
        let paths = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }) else {
            throw MCPProtocolError.invalidParams("\(key) must contain absolute paths")
        }
        return paths
    }

    static func seconds(in args: [String: Any]) throws -> Double {
        // JSON numbers arrive as Int or NSNumber; reject booleans, which bridge
        // to NSNumber (true -> 1.0) in Foundation.
        let value: Double?
        if let raw = args["seconds"], CFGetTypeID(raw as AnyObject) != CFBooleanGetTypeID() {
            if let number = raw as? Double { value = number }
            else if let number = raw as? Int { value = Double(number) }
            else if let number = raw as? NSNumber { value = number.doubleValue }
            else { value = nil }
        } else {
            value = nil
        }
        guard let value, value.isFinite,
              value >= 1, value <= 86_400 else {
            throw MCPProtocolError.invalidParams("seconds must be between 1 and 86400")
        }
        return value
    }
}

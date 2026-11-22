import Foundation

/// One locally exposed tool. `readOnly` decides whether the notch approval gate
/// runs before the handler is called.
struct MCPToolDescriptor: @unchecked Sendable {
    let name: String
    let description: String
    let readOnly: Bool
    let inputSchema: [String: Any]
}

enum MCPToolRegistry {
    static let all: [MCPToolDescriptor] = [
        MCPToolDescriptor(
            name: "tray.list",
            description: "List the files parked in the Droppy Basket (bounded to 25).",
            readOnly: true,
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "tray.add",
            description: "Park local files, by absolute path, in the Droppy Basket. Requires approval.",
            readOnly: false,
            inputSchema: [
                "type": "object",
                "properties": ["paths": ["type": "array", "items": ["type": "string"], "maxItems": 16]],
                "required": ["paths"],
            ]
        ),
        MCPToolDescriptor(
            name: "clipboard.list",
            description: "List recent clips as short previews (bounded to 30). Copy by id for the full text.",
            readOnly: true,
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "clipboard.copy",
            description: "Copy a saved clip, by id, to this Mac's pasteboard. Requires approval.",
            readOnly: false,
            inputSchema: [
                "type": "object",
                "properties": ["id": ["type": "string"]],
                "required": ["id"],
            ]
        ),
        MCPToolDescriptor(
            name: "transform.ops",
            description: "List the Transform operations this build offers. Read-only.",
            readOnly: true,
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "timer.start",
            description: "Start a countdown of 1 to 86400 seconds. Requires approval.",
            readOnly: false,
            inputSchema: [
                "type": "object",
                "properties": [
                    "seconds": ["type": "number", "minimum": 1, "maximum": 86_400],
                    "label": ["type": "string"],
                ],
                "required": ["seconds"],
            ]
        ),
        MCPToolDescriptor(
            name: "timer.stop",
            description: "Stop a countdown by id. Requires approval.",
            readOnly: false,
            inputSchema: [
                "type": "object",
                "properties": ["id": ["type": "string"]],
                "required": ["id"],
            ]
        ),
        MCPToolDescriptor(
            name: "timer.status",
            description: "Show running countdowns (bounded to 8). Read-only.",
            readOnly: true,
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
    ]

    static func tool(named name: String) -> MCPToolDescriptor? {
        all.first { $0.name == name }
    }

    static var listPayload: MCPToolResult {
        let tools: [[String: Any]] = all.map { tool in
            ["name": tool.name, "description": tool.description, "inputSchema": tool.inputSchema]
        }
        return MCPToolResult.json(["tools": tools], summary: "\(all.count) local tools")
    }
}

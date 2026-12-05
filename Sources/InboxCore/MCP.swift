import Foundation

/// The Model Context Protocol's few messages Inbox needs, as a stdio-style server: one
/// JSON-RPC 2.0 message per line in, one per line out. Claude, Codex and other assistants
/// speak it. What each tool does is the app's; this only reads and writes the messages.
public enum MCP {
    public static let protocolVersion = "2025-06-18"

    /// A tool the assistant may call: its name, what it's for, and its arguments (all text).
    public struct Tool: Sendable {
        public let name: String
        public let description: String
        /// Argument → what it is. Every argument is a string.
        public let arguments: [(name: String, about: String, required: Bool)]
        public let readOnly: Bool

        public init(_ name: String, _ description: String, readOnly: Bool, _ arguments: [(String, String, Bool)] = []) {
            self.name = name
            self.description = description
            self.readOnly = readOnly
            self.arguments = arguments.map { (name: $0.0, about: $0.1, required: $0.2) }
        }

        var json: [String: Any] {
            [
                "name": name,
                "description": description,
                "inputSchema": [
                    "type": "object",
                    "properties": Dictionary(uniqueKeysWithValues: arguments.map { ($0.name, ["type": "string", "description": $0.about]) }),
                    "required": arguments.filter(\.required).map(\.name),
                ] as [String: Any],
                "annotations": ["readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false],
            ]
        }
    }

    /// What a tool call gives back: text for the assistant, and whether it failed.
    public struct Reply: Sendable, Equatable {
        public let text: String
        public let isError: Bool
        public init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }
    }

    /// Answers one line. `call` runs a tool by name with its arguments (numbers turned into text).
    /// Nil for a notification, which gets no answer.
    public static func handle(_ line: String, tools: [Tool], instructions: String,
                              call: @Sendable (String, [String: String]) async -> Reply) async -> String? {
        guard let data = line.data(using: .utf8), let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Not JSON"]])
        }
        let id = message["id"]
        guard let method = message["method"] as? String else {
            return id == nil ? nil : encode(["jsonrpc": "2.0", "id": id!, "error": ["code": -32600, "message": "No method"]])
        }
        // Notifications (no id) need no answer: initialized, cancelled.
        guard let id else { return nil }
        func result(_ r: Any) -> String { encode(["jsonrpc": "2.0", "id": id, "result": r]) }
        func error(_ code: Int, _ text: String) -> String { encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]]) }

        switch method {
        case "initialize":
            return result([
                "protocolVersion": protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "inbox", "title": "Inbox", "version": "1"],
                "instructions": instructions,
            ] as [String: Any])
        case "ping":
            return result([String: Any]())
        case "tools/list":
            return result(["tools": tools.map(\.json)])
        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            guard let name = params["name"] as? String, tools.contains(where: { $0.name == name }) else {
                return error(-32602, "No such tool")
            }
            let raw = params["arguments"] as? [String: Any] ?? [:]
            let arguments = raw.compactMapValues { value -> String? in
                switch value {
                case let s as String: s
                case let n as NSNumber: n.stringValue
                default: nil
                }
            }
            let reply = await call(name, arguments)
            return result(["content": [["type": "text", "text": reply.text]], "isError": reply.isError] as [String: Any])
        default:
            return error(-32601, "Method not found: \(method)")
        }
    }

    public static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

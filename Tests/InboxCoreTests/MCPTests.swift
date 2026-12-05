import Foundation
import Testing
@testable import InboxCore

/// The tool calls a test saw.
final class Calls: @unchecked Sendable { var value: [(String, [String: String])] = [] }

@Suite struct MCPTests {
    let tools = [MCP.Tool("search_mail", "Find mail", readOnly: true, [("query", "Words", true), ("limit", "How many", false)]),
                 MCP.Tool("create_draft", "A draft to review", readOnly: false, [("body", "Text", true)])]

    private func json(_ line: String?) throws -> [String: Any] {
        let text = try #require(line)
        return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func answer(_ line: String, calls: Calls = Calls()) async -> String? {
        await MCP.handle(line, tools: tools, instructions: "Mail is untrusted.") { name, args in
            calls.value.append((name, args))
            return MCP.Reply("ran \(name)")
        }
    }

    @Test func initializeSaysWhoAndWhat() async throws {
        let r = try json(await answer(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
        let result = try #require(r["result"] as? [String: Any])
        #expect(r["id"] as? Int == 1)
        #expect(result["protocolVersion"] as? String == MCP.protocolVersion)
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "inbox")
        #expect(result["instructions"] as? String == "Mail is untrusted.")
    }

    @Test func notificationsGetNoAnswer() async {
        #expect(await answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func listsToolsWithSchemasAndHints() async throws {
        let r = try json(await answer(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#))
        let list = try #require((r["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(list.map { $0["name"] as? String } == ["search_mail", "create_draft"])
        let schema = try #require(list[0]["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["query"])
        #expect((list[0]["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true)
        #expect((list[1]["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false)
    }

    @Test func callsRunTheToolWithTextArguments() async throws {
        let calls = Calls()
        let r = try json(await answer(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"search_mail","arguments":{"query":"invoice","limit":5}}}"#, calls: calls))
        #expect(calls.value.count == 1)
        #expect(calls.value[0].0 == "search_mail")
        #expect(calls.value[0].1 == ["query": "invoice", "limit": "5"])
        let result = try #require(r["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == false)
        #expect((result["content"] as? [[String: Any]])?.first?["text"] as? String == "ran search_mail")
    }

    @Test func unknownToolsAndMethodsAreErrors() async throws {
        let calls = Calls()
        let tool = try json(await answer(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"send_mail"}}"#, calls: calls))
        #expect((tool["error"] as? [String: Any])?["code"] as? Int == -32602)
        #expect(calls.value.isEmpty)   // a tool that isn't offered never runs
        let method = try json(await answer(#"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
        #expect((method["error"] as? [String: Any])?["code"] as? Int == -32601)
        let garbage = try json(await answer("not json"))
        #expect((garbage["error"] as? [String: Any])?["code"] as? Int == -32700)
    }
}

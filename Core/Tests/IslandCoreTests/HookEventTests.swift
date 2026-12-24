import Foundation
import IslandCore
import Testing

struct HookEventTests {
    @Test(arguments: [
        (AgentKind.claude, #"{"hook_event_name":"PermissionRequest"}"#, "PermissionRequest"),
        (.codex, #"{"hook_event_name":"Stop"}"#, "Stop"),
        (.antigravity, #"{"hookEventName":"PreToolUse"}"#, "PreToolUse"),
    ])
    func `the event name is read in both spellings`(agent: AgentKind, json: String, name: String) throws {
        #expect(try HookEvent(agent: agent, json: Data(json.utf8)).name == name)
    }

    @Test(arguments: [
        (AgentKind.claude, "PermissionRequest", true),
        (.claude, "PreToolUse", false),
        (.claude, "Stop", false),
        (.codex, "PermissionRequest", true),
        (.codex, "PreToolUse", false),
        (.antigravity, "PreToolUse", true),
        (.antigravity, "PermissionRequest", false),
        (.antigravity, "Stop", false),
    ])
    func `only the event that asks counts as a permission request`(agent: AgentKind, name: String, expected: Bool) throws {
        let event = try HookEvent(agent: agent, json: Data(#"{"hook_event_name":"\#(name)"}"#.utf8))
        #expect(event.isPermissionRequest == expected)
    }

    @Test func `session and folder are found for every agent`() throws {
        let claude = try HookEvent(agent: .claude, json: Data(#"{"hook_event_name":"Stop","session_id":"s1","cwd":"/work/app"}"#.utf8))
        #expect(claude.sessionID == "s1")
        #expect(claude.cwd == "/work/app")

        let antigravity = try HookEvent(agent: .antigravity, json: Data(#"{"hookEventName":"Stop","conversationId":"c1"}"#.utf8))
        #expect(antigravity.sessionID == "c1")
        #expect(antigravity.cwd == nil)
    }

    @Test(arguments: ["[]", #""text""#, "", "{", "not json"])
    func `anything but an object is refused`(json: String) {
        #expect(throws: HookEventError.notAnObject) { try HookEvent(agent: .claude, json: Data(json.utf8)) }
    }

    @Test(arguments: ["{}", #"{"hook_event_name":""}"#, #"{"hook_event_name":7}"#])
    func `an event without a name is refused`(json: String) {
        #expect(throws: HookEventError.missingName) { try HookEvent(agent: .claude, json: Data(json.utf8)) }
    }

    @Test func `long numbers keep every digit`() throws {
        let json = #"{"hook_event_name":"Stop","id":1234567890123456789}"#
        let event = try HookEvent(agent: .claude, json: Data(json.utf8))
        let written = try JSONEncoder().encode(event.payload)
        #expect(String(decoding: written, as: UTF8.self).contains("1234567890123456789"))
    }

    @Test func `true and 1 stay different`() throws {
        let event = try HookEvent(agent: .claude, json: Data(#"{"hook_event_name":"Stop","a":true,"b":1,"c":null}"#.utf8))
        #expect(event.payload["a"] == .bool(true))
        #expect(event.payload["b"] == .number(1))
        #expect(event.payload["c"] == .null)
    }

    /// Results can be huge and come from outside; nothing here needs them.
    @Test func `what a tool returned is left out`() throws {
        let deep = String(repeating: "[", count: 400) + String(repeating: "]", count: 400)
        let json = #"{"hook_event_name":"PostToolUse","session_id":"s","tool_input":{"command":"ls"},"tool_response":\#(deep),"tool_calls":[{"tool_response":\#(deep)}]}"#
        let event = try HookEvent(agent: .claude, json: Data(json.utf8))
        #expect(event.payload["tool_response"] == nil)
        #expect(event.payload["tool_calls"] == nil)
        #expect(event.payload["tool_input"]?["command"] == "ls")
        #expect(event.sessionID == "s")
    }
}

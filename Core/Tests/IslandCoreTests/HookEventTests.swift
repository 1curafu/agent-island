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

    /// What people write to their agent is none of our business.
    @Test func `a prompt is left out`() throws {
        let json = #"{"hook_event_name":"UserPromptSubmit","session_id":"s","prompt":"a secret"}"#
        let event = try HookEvent(agent: .claude, json: Data(json.utf8))
        #expect(event.payload == .object(["hook_event_name": "UserPromptSubmit", "session_id": "s"]))
    }

    // MARK: What gets lost between JSON and Swift

    private func request(_ input: String) -> Data {
        Data(#"{"hook_event_name":"PermissionRequest","tool_name":"mcp__a__b","tool_input":\#(input)}"#.utf8)
    }

    /// Swift takes the first of two equal keys, and "é" for equal to "e" with an accent. The panel would
    /// show one argument and the tool might use the other.
    @Test(arguments: [
        #"{"a":1,"a":2}"#, "{\"\u{E9}\":1,\"e\u{301}\":2}", #"{"\u00e9":1,"e\u0301":2}"#, #"{"x":[{"a":1,"a":2}]}"#,
    ])
    func `a request with an argument that would vanish is refused`(input: String) {
        #expect(throws: HookEventError.notFaithful) { try HookEvent(agent: .claude, json: request(input)) }
    }

    /// Numbers keep 38 digits; more would be rounded without a word.
    @Test(arguments: ["1234567890123456789012345678901234567890", "1.00000000000000000000000000000000000000001", "[0.5,-1234567890123456789012345678901234567890e2]"])
    func `a request with a number that would be rounded is refused`(number: String) {
        #expect(throws: HookEventError.notFaithful) { try HookEvent(agent: .claude, json: request(#"{"n":\#(number)}"#)) }
    }

    @Test func `everything else comes through as it is`() throws {
        let digits = "12345678901234567890123456789012345678"
        let input = #"{"n":\#(digits),"small":[1.5e10,-2,0],"text":"a:b \\\":\\\" 1234567890123456789012345678901234567890 {\\","o":{"é":1,"e":{}}}"#
        let event = try HookEvent(agent: .claude, json: request(input))
        #expect(event.payload["tool_input"]?["n"] == .number(try #require(Decimal(string: digits))))
        #expect(event.payload["tool_input"]?["text"]?.string == #"a:b \":\" 1234567890123456789012345678901234567890 {\"#)
        #expect(event.payload["tool_input"]?["o"]?["é"] == .number(1))
    }

    /// Nobody approves these; a long number in a result must not cost us the news that the tool has run.
    @Test func `other events are not as strict`() throws {
        let json = #"{"hook_event_name":"PostToolUse","tool_response":{"n":1234567890123456789012345678901234567890,"a":1,"a":2}}"#
        #expect(try HookEvent(agent: .claude, json: Data(json.utf8)).name == "PostToolUse")
    }

    // MARK: Last words

    private func event(_ fields: [String: JSONValue], agent: AgentKind = .claude) throws -> HookEvent {
        try HookEvent(agent: agent, json: JSONEncoder().encode(JSONValue.object(fields)))
    }

    @Test func `of the last message only the end goes to the app, and only when the agent stops`() throws {
        let text = String(repeating: "a", count: 5000) + " Merge it?"
        let stop = try event(["hook_event_name": "Stop", "last_assistant_message": .string(text)])
        #expect(stop.payload["last_assistant_message"] == .string(String(text.suffix(4000))))
        for name in ["SubagentStop", "PostToolUse", "Whatever"] {
            #expect(try event(["hook_event_name": .string(name), "last_assistant_message": .string(text)]).payload["last_assistant_message"] == nil)
        }
        #expect(try event(["hook_event_name": "Stop", "last_assistant_message": .number(1)]).payload["last_assistant_message"] == nil)
    }

    @Test func `what runs in the background stays with the agent`() throws {
        let stop = try event(["hook_event_name": "Stop", "session_crons": .array([.object(["prompt": "secret"])]), "background_tasks": .array(["x"])])
        #expect(stop.payload == .object(["hook_event_name": "Stop"]))
    }
}

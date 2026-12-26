import Foundation
import IslandCore
import Testing

struct WireTests {
    private let id = UUID()

    private func message(payload: JSONValue = .object([:])) -> BridgeMessage {
        BridgeMessage(
            id: id, agent: .claude, event: "PermissionRequest", needsReply: true, payload: payload,
            origin: Origin(termProgram: "Terminal", bundleIdentifier: "com.example.term", parentPIDs: [12, 7])
        )
    }

    @Test func `a bridge message survives the trip`() throws {
        let sent = message(payload: .object(["cwd": "/work/app", "n": .number(3), "list": .array([.null, .bool(false)])]))
        #expect(try Wire.decode(BridgeMessage.self, from: Wire.encode(sent)) == sent)
    }

    @Test(arguments: [
        HookDecision.allow, .allowAlways(rule: 0), .allowAlways(rule: 3), .answer([[0]]), .answer([[1], [0, 2]]), .deny(message: "no"),
        .deny(message: nil), .deferToAgent,
    ])
    func `a decision survives the trip`(decision: HookDecision) throws {
        let sent = AppMessage.decision(id: id, decision)
        #expect(try Wire.decode(AppMessage.self, from: Wire.encode(sent)) == sent)
    }

    @Test func `accepted survives the trip`() throws {
        #expect(try Wire.decode(AppMessage.self, from: Wire.encode(AppMessage.accepted(id: id))) == .accepted(id: id))
    }

    @Test func `a message is exactly one line`() throws {
        let line = try Wire.encode(message(payload: .object(["command": "echo 1\necho 2\r\n\u{2028}👩‍💻"])))
        #expect(line.count { $0 == UInt8(ascii: "\n") } == 1)
        #expect(line.last == UInt8(ascii: "\n"))
        #expect(try Wire.decode(BridgeMessage.self, from: line).payload["command"] == "echo 1\necho 2\r\n\u{2028}👩‍💻")
    }

    @Test func `the format is the documented one`() throws {
        let line = try Wire.encode(AppMessage.decision(id: id, .deferToAgent))
        let json = try JSONDecoder().decode(JSONValue.self, from: line)
        #expect(json == .object(["v": .number(1), "id": .string(id.uuidString), "type": "decision", "decision": "defer"]))
        let rule = try JSONDecoder().decode(JSONValue.self, from: Wire.encode(AppMessage.decision(id: id, .allowAlways(rule: 2))))
        #expect(rule == .object(["v": .number(1), "id": .string(id.uuidString), "type": "decision", "decision": "allow", "rule": .number(2)]))
        let answer = try JSONDecoder().decode(JSONValue.self, from: Wire.encode(AppMessage.decision(id: id, .answer([[1], [0, 2]]))))
        #expect(answer["decision"] == "answer")
        #expect(answer["picks"] == .array([.array([.number(1)]), .array([.number(0), .number(2)])]))
    }

    @Test(arguments: [
        #"{"v":2,"id":"ID","type":"decision","decision":"allow"}"#,
        #"{"id":"ID","type":"decision","decision":"allow"}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"yes"}"#,
        #"{"v":1,"id":"ID","type":"decision"}"#,
        #"{"v":1,"id":"ID","type":"allow","decision":"allow"}"#,
        #"{"v":1,"id":"not-an-id","type":"decision","decision":"allow"}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"allow","rule":1.5}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"allow","rule":"1"}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"allow","rule":null}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"allow","rule":true}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"allow","rule":99999999999999999999}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"answer"}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"answer","picks":null}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"answer","picks":[0]}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"answer","picks":[["0"]]}"#,
        #"{"v":1,"id":"ID","type":"decision","decision":"answer","picks":[[0.5]]}"#,
        "",
    ])
    func `an app message we do not understand is refused`(template: String) {
        let line = Data(template.replacing("ID", with: id.uuidString).utf8)
        #expect(throws: (any Error).self) { try Wire.decode(AppMessage.self, from: line) }
    }

    @Test func `a bridge message of another version is refused`() throws {
        let line = String(decoding: try Wire.encode(message()), as: UTF8.self)
        #expect(line.contains(#""v":1"#))
        #expect(throws: (any Error).self) {
            try Wire.decode(BridgeMessage.self, from: Data(line.replacing(#""v":1"#, with: #""v":2"#).utf8))
        }
    }

    /// A project can set the environment its agent, and so the bridge, runs in.
    @Test func `the environment cannot move the socket`() async {
        await #expect(processExitsWith: .success) {
            setenv("CFFIXED_USER_HOME", "/tmp/elsewhere", 1)
            setenv("HOME", "/tmp/elsewhere", 1)
            let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
            #expect(Wire.socketPath == home + "/Library/Application Support/AgentIsland/island.sock")
        }
    }
}

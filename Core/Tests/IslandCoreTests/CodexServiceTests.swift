import Foundation
import Testing
@testable import IslandCore

/// The Codex CLI can leave its work to a service in the background. That one runs the hooks, and knows only the app
/// that happened to start it first.
struct CodexServiceTests {
    /// Terminal 100 with a shell and Codex 102, editor 200 with Codex 201, the service 300 with its child 301.
    private static let processes = [
        RunningProcess(id: 100, parent: 1, name: "Terminal", hasTerminal: false),
        RunningProcess(id: 101, parent: 100, name: "zsh", hasTerminal: true),
        RunningProcess(id: 102, parent: 101, name: "codex", hasTerminal: true),
        RunningProcess(id: 200, parent: 1, name: "zed", hasTerminal: false),
        RunningProcess(id: 201, parent: 200, name: "codex", hasTerminal: true),
        RunningProcess(id: 300, parent: 1, name: "codex", hasTerminal: false),
        RunningProcess(id: 301, parent: 300, name: "codex", hasTerminal: false),
        RunningProcess(id: 400, parent: 1, name: "ChatGPT", hasTerminal: false),
        RunningProcess(id: 401, parent: 400, name: "codex", hasTerminal: false),
    ]
    private static let service = Origin(termProgram: "old", bundleIdentifier: "com.example.first", parentPIDs: [301, 300])

    private func origin(_ origin: Origin, folder: String?, folders: [Int32: String], without: Set<Int32> = []) -> Origin {
        origin.pastCodexService(folder: folder, processes: Self.processes.filter { !without.contains($0.id) }) { folders[$0] }
    }

    @Test func `the window with Codex in the folder of the request`() {
        let folders: [Int32: String] = [102: "/work/a", 201: "/work/b", 300: "/work/b", 301: "/work/b"]
        #expect(origin(Self.service, folder: "/work/a", folders: folders) == Origin(parentPIDs: [102, 101, 100]))
        #expect(origin(Self.service, folder: "/work/b", folders: folders) == Origin(parentPIDs: [201, 200]))
    }

    @Test func `the only window, when the folder of the request is not known`() {
        #expect(origin(Self.service, folder: nil, folders: [:], without: [201]) == Origin(parentPIDs: [102, 101, 100]))
    }

    @Test func `rather no app than a wrong one`() {
        // Two apps, and nothing tells which.
        #expect(origin(Self.service, folder: "/work/a", folders: [102: "/work/a", 201: "/work/a"]) == Origin())
        #expect(origin(Self.service, folder: "/work/c", folders: [102: "/work/a", 201: "/work/b"]) == Origin())
        // The window with this task has been closed, and another one is open.
        #expect(origin(Self.service, folder: "/work/c", folders: [102: "/work/a"], without: [201]) == Origin())
        // Nobody has a window open. The name the service has kept says nothing.
        #expect(origin(Self.service, folder: "/work/a", folders: [:], without: [102, 201]) == Origin())
    }

    @Test func `everything else stays as it was`() {
        for parents: [Int32] in [[102, 101, 100], [401, 400], [101, 100], [999], []] {
            let direct = Origin(termProgram: "tmux", bundleIdentifier: "com.example.term", parentPIDs: parents)
            #expect(origin(direct, folder: "/work/b", folders: [201: "/work/b"]) == direct)
        }
    }

    /// Nobody at this Mac may see the panel, and Codex shows nothing while it waits for us.
    @Test func `over SSH an agent asks itself, unless it does so anyway`() {
        let names: [Int32: String] = [10: "codex", 11: "zsh", 12: "sshd-session", 13: "Terminal", 14: "sshd"]
        func asksItself(_ agent: AgentKind, _ parents: [Int32]) -> Bool {
            BridgeRunner.asksItself(agent, from: Origin(parentPIDs: parents)) { names[$0] }
        }
        #expect(asksItself(.codex, [10, 11, 12]) && asksItself(.codex, [10, 11, 14]) && asksItself(.antigravity, [11, 12]))
        #expect(!asksItself(.codex, [10, 11, 13]) && !asksItself(.codex, []) && !asksItself(.codex, [99]))
        #expect(!asksItself(.claude, [10, 11, 12]))
    }

    @Test func `what the system tells of this process`() throws {
        let me = try #require(RunningProcess.all().first { $0.id == getpid() })
        #expect(me.parent == getppid() && !me.name.isEmpty)
        let folder = try #require(RunningProcess.folder(of: getpid()))
        #expect(folder == URL(filePath: FileManager.default.currentDirectoryPath).path)
        #expect(RunningProcess.folder(of: 1) == nil)
        #expect(RunningProcess.name(of: getpid()) == me.name && RunningProcess.name(of: 1) == "launchd")
        #expect(Origin.program(of: getpid())?.contains("/" + me.name) == true, "the name is cut at 16 bytes")
    }
}

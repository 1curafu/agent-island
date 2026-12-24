import Foundation
import IslandCore
import os
import Testing

struct TranscriptWatchTests {
    /// What the watch has reported so far.
    private final class Calls: Sendable {
        private let ids = OSAllocatedUnfairLock(initialState: [String]())
        func add(_ call: StartedCall) { ids.withLock { $0.append(call.callID) } }

        var soFar: [String] { ids.withLock { $0 } }

        /// Waits for this call and returns everything reported up to it.
        func upTo(_ last: String) async throws -> [String] {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if soFar.last == last { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            return soFar
        }
    }

    private let file = FileManager.default.temporaryDirectory.appending(path: "transcript-\(UUID().uuidString).jsonl")
    private let calls = Calls()

    private func line(_ id: String, command: String = "make") -> String {
        #"{"type":"call-started","sessionId":"s","timestamp":"2026-01-01T00:00:00Z","toolUseId":"\#(id)","name":"Bash","input":{"command":"\#(command)"}}"# + "\n"
    }

    private func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private func watch(_ start: String = "") throws -> TranscriptWatch {
        try Data(start.utf8).write(to: file)
        return try watch(reportingTo: calls)
    }

    private func watch(reportingTo calls: Calls) throws -> TranscriptWatch {
        let watch = TranscriptWatch(path: file.path(percentEncoded: false)) { calls.add($0) }
        return try #require(watch)
    }

    // MARK: One line

    @Test func `a started call is read with everything that tells it apart`() throws {
        let call = try #require(StartedCall(line: Data(line("toolu_1", command: "make all").utf8)))
        #expect(call.session == "s")
        #expect(call.callID == "toolu_1")
        #expect(call.tool == "Bash")
        #expect(call.input == .object(["command": "make all"]))
    }

    @Test(arguments: [
        #"{"type":"assistant","sessionId":"s","toolUseId":"t","name":"Bash","input":{}}"#,
        #"{"type":"user","text":"call-started","sessionId":"s","toolUseId":"t","name":"Bash","input":{}}"#,
        #"{"type":"call-started","toolUseId":"t","name":"Bash","input":{}}"#,
        #"{"type":"call-started","sessionId":"s","name":"Bash","input":{}}"#,
        #"{"type":"call-started","sessionId":"s","toolUseId":"t","input":{}}"#,
        #"{"type":"call-started","sessionId":"s","toolUseId":"t","name":"Bash"}"#,
        #"{"type":"call-started","sessionId":7,"toolUseId":"t","name":"Bash","input":{}}"#,
        #"["call-started"]"#,
        #"{"type":"call-started""#,
        "",
    ])
    func `any other line is nothing`(line: String) {
        #expect(StartedCall(line: Data(line.utf8)) == nil)
    }

    // MARK: A file that grows

    @Test func `calls are reported as they are written`() async throws {
        let watch = try watch()
        defer { watch.stop() }
        try append(line("a"))
        #expect(try await calls.upTo("a") == ["a"])
        try append(line("b") + line("c"))
        #expect(try await calls.upTo("c") == ["a", "b", "c"])
    }

    @Test func `what was there before is not reported`() async throws {
        let watch = try watch(line("old"))
        defer { watch.stop() }
        try append(line("new"))
        #expect(try await calls.upTo("new") == ["new"])
    }

    @Test func `a line written in two halves is one call`() async throws {
        let watch = try watch()
        defer { watch.stop() }
        let text = line("a")
        try append(String(text.prefix(40)))
        try await Task.sleep(for: .milliseconds(50))
        try append(String(text.dropFirst(40)))
        #expect(try await calls.upTo("a") == ["a"])
    }

    @Test func `other lines and garbage are passed over`() async throws {
        let watch = try watch()
        defer { watch.stop() }
        try append("\n\n{\"type\":\"assistant\"}\nnot json call-started\n\u{0}\u{1}\n" + line("a"))
        #expect(try await calls.upTo("a") == ["a"])
    }

    @Test func `a line that is far too long is passed over`() async throws {
        let watch = try watch()
        defer { watch.stop() }
        try append(line("huge", command: String(repeating: "x", count: Wire.maxLineBytes)) + line("a"))
        #expect(try await calls.upTo("a") == ["a"])
    }

    @Test func `a file cut short goes on from there`() async throws {
        let watch = try watch(line("old") + line("older"))
        defer { watch.stop() }
        try append(line("a"))
        #expect(try await calls.upTo("a") == ["a"])
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(line("old").utf8.count))
        try handle.close()
        try await Task.sleep(for: .milliseconds(50))
        try append(line("b"))
        #expect(try await calls.upTo("b") == ["a", "b"])
    }

    @Test func `a file replaced by another one is let go`() async throws {
        let watch = try watch()
        defer { watch.stop() }
        try Data(line("other file").utf8).write(to: file, options: .atomic)
        try append(line("still the other file"))
        // A second watch on the new file shows when everything has arrived.
        let later = Calls()
        let second = try self.watch(reportingTo: later)
        defer { second.stop() }
        try append(line("end"))
        #expect(try await later.upTo("end") == ["end"])
        try await Task.sleep(for: .milliseconds(50))
        #expect(calls.soFar.isEmpty)
    }

    @Test func `a stopped watch is silent`() async throws {
        let stopped = try watch()
        stopped.stop()
        stopped.stop()
        let later = Calls()
        let second = try self.watch(reportingTo: later)
        defer { second.stop() }
        try append(line("a"))
        #expect(try await later.upTo("a") == ["a"])
        try await Task.sleep(for: .milliseconds(50))
        #expect(calls.soFar.isEmpty)
    }

    // MARK: Not a file to watch

    @Test(.timeLimit(.minutes(1)))
    func `only an ordinary file is watched, and opening never waits`() throws {
        let folder = FileManager.default.temporaryDirectory.path(percentEncoded: false)
        let pipe = folder + "pipe-\(UUID().uuidString)"
        #expect(mkfifo(pipe, 0o600) == 0)
        defer { unlink(pipe) }
        for path in [folder, pipe, folder + "missing-\(UUID().uuidString)", "", "/dev/null"] {
            let watch = TranscriptWatch(path: path) { _ in }
            #expect(watch == nil, "\(path)")
        }
    }
}

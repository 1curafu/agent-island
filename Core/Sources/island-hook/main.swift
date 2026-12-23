import Darwin
import Foundation
import IslandCore
import System

// A closed pipe must not kill us with a signal: for Antigravity a crashed hook means "allow".
signal(SIGPIPE, SIG_IGN)

let reply = BridgeRunner.run(
    arguments: Array(CommandLine.arguments.dropFirst()), input: .standardInput, output: .standardOutput
)
if let reply {
    _ = try? FileDescriptor.standardOutput.writeAll(Data(reply.utf8))
}
exit(0)

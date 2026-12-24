import Foundation
import IslandCore

/// Stands in for the app: plays one script per connection. Written against plain sockets so that a
/// mistake in our own socket code cannot hide itself.
final class ScriptedListener: Sendable {
    let path: String
    private let descriptor: Int32

    /// Without a script connections wait in the backlog for ever, like in a frozen app.
    init(_ script: (@Sendable (Peer) -> Void)? = nil) throws {
        path = Self.temporaryPath()
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(descriptor, 16) == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
        guard let script else { return }

        Thread.detachNewThread { [descriptor] in
            while true {
                let peer = accept(descriptor, nil, nil)
                guard peer >= 0 else { return }
                Thread.detachNewThread {
                    script(Peer(descriptor: peer))
                    close(peer)
                }
            }
        }
    }

    deinit {
        close(descriptor)
        unlink(path)
    }

    /// The socket file stays behind, as after a crash.
    static func deadSocket() throws -> String {
        let path = temporaryPath()
        let listener = try ScriptedListener()
        guard rename(listener.path, path) == 0 else { throw POSIXError(.ENOENT) }
        return path
    }

    static func temporaryPath() -> String {
        NSTemporaryDirectory() + "ai-" + UUID().uuidString.prefix(8)
    }
}

struct Peer: Sendable {
    let descriptor: Int32

    init(descriptor: Int32) {
        self.descriptor = descriptor
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// One byte at a time is slow and cannot be wrong.
    func readMessage() -> BridgeMessage? {
        var line = Data()
        var byte: UInt8 = 0
        while read(descriptor, &byte, 1) == 1 {
            line.append(byte)
            if byte == UInt8(ascii: "\n") { return try? Wire.decode(BridgeMessage.self, from: line) }
        }
        return nil
    }

    func send(_ message: AppMessage) {
        if let line = try? Wire.encode(message) { send(line) }
    }

    func send(_ data: Data) {
        var rest = data[...]
        while !rest.isEmpty {
            let written = rest.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            guard written > 0 else { return }
            rest = rest.dropFirst(written)
        }
    }

    func waitUntilClosed() {
        var byte: UInt8 = 0
        while read(descriptor, &byte, 1) > 0 {}
    }
}

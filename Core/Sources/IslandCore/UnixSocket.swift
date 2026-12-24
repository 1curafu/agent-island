import Foundation
import System

enum SocketError: Error, Equatable {
    case timedOut
    case closed
    case lineTooLong
    case pathTooLong
    case system(Errno)

    static var last: SocketError { .system(Errno(rawValue: errno)) }
}

/// Unix sockets that never wait longer than they are told to.
enum UnixSocket {
    static func connect(path: String) throws -> FileDescriptor {
        let descriptor = try open()
        do {
            // For a local socket this answers at once: connected, refused or not there.
            try withAddress(of: path) { address, length in
                guard Darwin.connect(descriptor.rawValue, address, length) == 0 else { throw SocketError.last }
            }
            return descriptor
        } catch {
            try? descriptor.close()
            throw error
        }
    }

    /// Only the current user can connect. A socket file that is already there is replaced.
    static func listen(path: String) throws -> FileDescriptor {
        let descriptor = try open()
        do {
            try withAddress(of: path) { address, length in
                var info = stat()
                if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { unlink(path) }
                guard bind(descriptor.rawValue, address, length) == 0,
                      // Before `listen`, so that nobody gets in while the mode is still the default one.
                      chmod(path, 0o600) == 0,
                      Darwin.listen(descriptor.rawValue, 64) == 0 else { throw SocketError.last }
            }
            return descriptor
        } catch {
            try? descriptor.close()
            throw error
        }
    }

    /// - Returns: `nil` when nobody is waiting to connect.
    static func accept(on listener: FileDescriptor) -> FileDescriptor? {
        let raw = Darwin.accept(listener.rawValue, nil, nil)
        guard raw >= 0 else { return nil }
        configure(raw)
        return FileDescriptor(rawValue: raw)
    }

    static func write(_ data: Data, to descriptor: FileDescriptor, deadline: ContinuousClock.Instant) throws {
        var rest = data[...]
        while !rest.isEmpty {
            let written = rest.withUnsafeBytes { Darwin.write(descriptor.rawValue, $0.baseAddress, $0.count) }
            if written > 0 {
                rest = rest.dropFirst(written)
            } else if errno == EAGAIN {
                try wait(for: POLLOUT, on: descriptor, deadline: deadline)
            } else if errno != EINTR {
                throw SocketError.last
            }
        }
    }

    /// Returns when the descriptor is ready or broken; the read or write that follows tells which.
    /// - Parameter reader: whoever waits for our answer. When it goes away, so does the reason to wait.
    static func wait(
        for events: Int32, on descriptor: FileDescriptor, deadline: ContinuousClock.Instant,
        whileOpen reader: FileDescriptor? = nil
    ) throws {
        var watched = [pollfd(fd: descriptor.rawValue, events: Int16(events), revents: 0)]
        if let reader { watched.append(pollfd(fd: reader.rawValue, events: Int16(POLLHUP), revents: 0)) }

        while true {
            let left = ContinuousClock.now.duration(to: deadline)
            guard left > .zero else { throw SocketError.timedOut }
            // In slices: poll's own clock stops while the Mac sleeps, the deadline does not.
            let slice = min(left, .seconds(1)) / .milliseconds(1)
            let ready = poll(&watched, nfds_t(watched.count), Int32(slice.rounded(.up)))
            if ready < 0, errno != EINTR { throw SocketError.last }
            guard ready > 0 else { continue }
            if watched[0].revents != 0 { return }
            if watched.count > 1, watched[1].revents & Int16(POLLHUP | POLLERR) != 0 { throw SocketError.closed }
        }
    }

    private static func open() throws -> FileDescriptor {
        let raw = socket(AF_UNIX, SOCK_STREAM, 0)
        guard raw >= 0 else { throw SocketError.last }
        configure(raw)
        return FileDescriptor(rawValue: raw)
    }

    private static func configure(_ raw: Int32) {
        var on: Int32 = 1
        setsockopt(raw, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(raw, F_SETFL, fcntl(raw, F_GETFL) | O_NONBLOCK)
        _ = fcntl(raw, F_SETFD, FD_CLOEXEC)
    }

    private static func withAddress(of path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> Void) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        // One byte is left for the closing zero.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw SocketError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// Reads line by line and keeps what came after the line for the next call.
struct LineReader {
    let descriptor: FileDescriptor
    let maxBytes: Int
    private var buffer = Data()

    init(_ descriptor: FileDescriptor, maxBytes: Int) {
        self.descriptor = descriptor
        self.maxBytes = maxBytes
    }

    /// - Returns: `nil` when the other side closed; an unfinished line is dropped.
    mutating func next(deadline: ContinuousClock.Instant, whileOpen reader: FileDescriptor? = nil) throws -> Data? {
        var searched = 0
        while true {
            if let end = buffer.dropFirst(searched).firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(buffer[..<end])
                buffer = Data(buffer[(end + 1)...])
                return line
            }
            searched = buffer.count
            guard buffer.count <= maxBytes else { throw SocketError.lineTooLong }

            try UnixSocket.wait(for: POLLIN, on: descriptor, deadline: deadline, whileOpen: reader)
            guard let chunk = try descriptor.readAvailable() else { continue }
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }
}

extension FileDescriptor {
    /// - Returns: what is there, empty at the end, `nil` when nothing has arrived yet.
    func readAvailable() throws -> Data? {
        var chunk = Data(count: 64 * 1024)
        let count = chunk.withUnsafeMutableBytes { Darwin.read(rawValue, $0.baseAddress, $0.count) }
        if count >= 0 { return chunk.prefix(count) }
        if errno == EAGAIN || errno == EINTR { return nil }
        throw SocketError.last
    }
}

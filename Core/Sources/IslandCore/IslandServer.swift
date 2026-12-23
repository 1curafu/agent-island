import Foundation
import System

public enum ServerError: Error, Equatable {
    case alreadyRunning
    case pathTooLong
    case system(Int32)
}

public enum ServerEvent: Sendable {
    case message(BridgeMessage, BridgeConnection)
    /// The bridge hung up before it was answered: the agent was closed or asked in its own window.
    case closed(BridgeConnection.ID)
}

/// One bridge waiting for its answer. The answer goes back over this connection and no other.
public struct BridgeConnection: Sendable, Identifiable {
    public let id: UUID
    fileprivate let server: IslandServer

    /// Tells the bridge that the request is in the queue, so that it keeps waiting.
    public func accept() { server.accept(id) }

    /// Sends the decision and hangs up; later calls do nothing.
    public func reply(_ decision: HookDecision) { server.reply(decision, to: id) }
}

/// The app's end of the socket.
///
/// `@unchecked Sendable`: everything mutable is touched only on `queue`.
public final class IslandServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.agentisland.server", qos: .userInitiated)
    private let socketPath: String
    private var running: Running?
    private var connections: [UUID: Connection] = [:]

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    public func start() throws(ServerError) -> AsyncStream<ServerEvent> {
        let result = queue.sync { Result { try startOnQueue() } }
        do {
            return try result.get()
        } catch let error as ServerError {
            throw error
        } catch SocketError.pathTooLong {
            throw .pathTooLong
        } catch SocketError.system(let code) {
            throw .system(code.rawValue)
        } catch {
            throw .system(EIO)
        }
    }

    /// Closes every connection, which sends the agents behind them to their own prompts.
    public func stop() {
        queue.sync {
            guard let running else { return }
            self.running = nil
            unlink(socketPath)
            running.source.cancel()
            for id in Array(connections.keys) { hangUp(id) }
            running.events.finish()
            // Closing alone is not enough: a process being started at this moment holds a copy for an instant.
            flock(running.lock.rawValue, LOCK_UN)
            try? running.lock.close()
        }
    }

    // MARK: On the queue

    private struct Running {
        /// Held for as long as this copy of the app is the one that listens.
        let lock: FileDescriptor
        let source: any DispatchSourceRead
        let events: AsyncStream<ServerEvent>.Continuation
    }

    private final class Connection {
        let descriptor: FileDescriptor
        let source: any DispatchSourceRead
        var buffer = Data()
        /// Set once the bridge has told what it wants.
        var messageID: UUID?

        init(descriptor: FileDescriptor, source: any DispatchSourceRead) {
            self.descriptor = descriptor
            self.source = source
        }
    }

    private func startOnQueue() throws -> AsyncStream<ServerEvent> {
        guard running == nil else { throw ServerError.alreadyRunning }
        let folder = URL(filePath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard chmod(folder.path(percentEncoded: false), 0o700) == 0 else { throw SocketError.last }

        let lock = try takeLock()
        let listener: FileDescriptor
        do {
            listener = try UnixSocket.listen(path: socketPath)
        } catch {
            try? lock.close()
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listener.rawValue, queue: queue)
        source.setEventHandler { [weak self] in
            while let descriptor = UnixSocket.accept(on: listener) { self?.add(descriptor) }
        }
        source.setCancelHandler { try? listener.close() }

        let (events, continuation) = AsyncStream.makeStream(of: ServerEvent.self)
        running = Running(lock: lock, source: source, events: continuation)
        source.activate()
        return events
    }

    /// The system drops the lock when the process ends, however it ends.
    private func takeLock() throws -> FileDescriptor {
        let raw = open(socketPath + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard raw >= 0 else { throw SocketError.last }
        guard flock(raw, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(raw)
            throw error == EWOULDBLOCK ? ServerError.alreadyRunning : ServerError.system(error)
        }
        return FileDescriptor(rawValue: raw)
    }

    private func add(_ descriptor: FileDescriptor) {
        let id = UUID()
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor.rawValue, queue: queue)
        source.setEventHandler { [weak self] in self?.read(id) }
        source.setCancelHandler { try? descriptor.close() }
        connections[id] = Connection(descriptor: descriptor, source: source)
        source.activate()
    }

    private func read(_ id: UUID) {
        guard let connection = connections[id] else { return }
        do {
            while let chunk = try connection.descriptor.readAvailable() {
                guard !chunk.isEmpty else { return lost(id) }
                // After its one message the bridge has nothing more to say.
                guard connection.messageID == nil else { continue }
                if let end = chunk.firstIndex(of: UInt8(ascii: "\n")) {
                    connection.buffer.append(chunk[..<end])
                    let message = try Wire.decode(BridgeMessage.self, from: connection.buffer)
                    connection.buffer = Data()
                    connection.messageID = message.id
                    running?.events.yield(.message(message, BridgeConnection(id: id, server: self)))
                } else {
                    connection.buffer.append(chunk)
                    guard connection.buffer.count <= Wire.maxLineBytes else { return hangUp(id) }
                }
            }
        } catch {
            lost(id)
        }
    }

    private func lost(_ id: UUID) {
        let wasWaiting = connections[id]?.messageID != nil
        hangUp(id)
        if wasWaiting { running?.events.yield(.closed(id)) }
    }

    private func hangUp(_ id: UUID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        // The descriptor is closed when the source lets go of it; the bridge should not wait for that.
        shutdown(connection.descriptor.rawValue, SHUT_RDWR)
        connection.source.cancel()
    }

    // MARK: From BridgeConnection

    fileprivate func accept(_ id: UUID) {
        queue.async { [self] in
            guard let messageID = connections[id]?.messageID else { return }
            send(.accepted(id: messageID), to: id)
        }
    }

    fileprivate func reply(_ decision: HookDecision, to id: UUID) {
        queue.async { [self] in
            guard let messageID = connections[id]?.messageID else { return }
            send(.decision(id: messageID, decision), to: id)
            hangUp(id)
        }
    }

    private func send(_ message: AppMessage, to id: UUID) {
        guard let connection = connections[id], let line = try? Wire.encode(message) else { return }
        // A few hundred bytes always fit into the socket's buffer; the limit is for a bridge that is stuck.
        try? UnixSocket.write(line, to: connection.descriptor, deadline: .now + .milliseconds(200))
    }
}

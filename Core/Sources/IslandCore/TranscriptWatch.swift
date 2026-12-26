import Foundation
import System

/// A tool call the agent has begun to carry out: somebody allowed it.
public struct StartedCall: Sendable, Equatable {
    public let session: String
    public let callID: String
    public let tool: String
    public let input: JSONValue

    private static let type = "call-started"

    /// - Parameter line: a line of Claude Code's transcript. The result is `nil` for every other kind of line.
    public init?(line: Data) {
        // Most lines are something else, and some of them are megabytes long.
        guard line.range(of: Data(Self.type.utf8)) != nil,
              let row = try? JSONDecoder().decode(JSONValue.self, from: line), row["type"]?.string == Self.type,
              let session = row["sessionId"]?.string, let callID = row["toolUseId"]?.string,
              let tool = row["name"]?.string, let input = row["input"] else { return nil }
        self.session = session
        self.callID = callID
        self.tool = tool
        self.input = input
    }
}

/// Reports the calls that start in one session, from the transcript Claude Code keeps of it.
///
/// No hook event says "allowed in the terminal". The transcript is not a documented interface: when it
/// changes, nothing is reported any more, and requests leave the panel only when their tool has run.
///
/// `@unchecked Sendable`: everything mutable is touched only on `queue`.
public final class TranscriptWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.agentisland.transcript", qos: .userInitiated)
    private let descriptor: FileDescriptor
    private let source: any DispatchSourceFileSystemObject
    private let onStart: @Sendable (StartedCall) -> Void

    private var offset: Int64
    /// The beginning of a line whose end has not been written yet.
    private var buffer = Data()
    /// In the middle of a line that is too long to keep.
    private var isSkipping = false

    /// Reports only what is written from now on.
    /// - Returns: `nil` when this is not an ordinary file that can be read.
    public init?(path: String, onStart: @escaping @Sendable (StartedCall) -> Void) {
        // Without O_NONBLOCK, opening a pipe would wait for somebody to write to it.
        guard let descriptor = try? FileDescriptor.open(FilePath(path), .readOnly, options: [.nonBlocking, .closeOnExec]) else { return nil }
        guard let size = Self.size(of: descriptor) else {
            try? descriptor.close()
            return nil
        }
        self.descriptor = descriptor
        self.onStart = onStart
        offset = size
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor.rawValue, eventMask: [.write, .extend, .attrib], queue: queue)
        source.setCancelHandler { try? descriptor.close() }
        source.setEventHandler { [weak self] in self?.read() }
        // Something may have been written before the source was listening.
        source.setRegistrationHandler { [weak self] in self?.read() }
        source.activate()
    }

    deinit { source.cancel() }

    /// A call that is being read at this moment may still be reported.
    public func stop() { source.cancel() }

    /// `nil` for anything but an ordinary file.
    private static func size(of descriptor: FileDescriptor) -> Int64? {
        var info = stat()
        guard fstat(descriptor.rawValue, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return info.st_size
    }

    private func read() {
        guard !source.isCancelled, let size = Self.size(of: descriptor) else { return }
        if size < offset {
            // Cut short. What is left was there before.
            offset = size
            buffer = Data()
            isSkipping = false
        }
        while let chunk = readChunk(), !chunk.isEmpty {
            offset += Int64(chunk.count)
            take(chunk)
        }
    }

    private func readChunk() -> Data? {
        var chunk = Data(count: 64 * 1024)
        guard let count = try? chunk.withUnsafeMutableBytes({ try descriptor.read(fromAbsoluteOffset: offset, into: $0) }) else { return nil }
        return chunk.prefix(count)
    }

    private func take(_ chunk: Data) {
        var rest = chunk
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            keep(rest[..<end])
            if !isSkipping, let call = StartedCall(line: buffer) { onStart(call) }
            buffer = Data()
            isSkipping = false
            rest = rest[(end + 1)...]
        }
        keep(rest)
    }

    private func keep(_ part: Data) {
        isSkipping = isSkipping || buffer.count + part.count > Wire.maxLineBytes
        if isSkipping { buffer = Data() } else { buffer.append(part) }
    }
}

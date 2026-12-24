import Foundation
import os

/// What the bridge found out about a file that a request changes, or about one part of a change to it.
public struct FileFacts: Codable, Sendable, Equatable {
    /// As the request has it.
    public let path: String
    /// Where writing to it really goes, links followed.
    public let realPath: String?
    public let exists: Bool
    /// Where the old text starts, counted from 1.
    public let line: Int?
    /// How often the old text is there, when all of them are replaced.
    public let matches: Int?

    public init(path: String, realPath: String?, exists: Bool, line: Int?, matches: Int?) {
        self.path = path
        self.realPath = realPath
        self.exists = exists
        self.line = line
        self.matches = matches
    }
}

extension FileFacts {
    private static let maxFiles = 50

    /// In the order of the request: one for a file, and in a patch one for every part of an update instead and one more
    /// for the name it moves to. `Diff.lines(patch:facts:)` counts on it.
    ///
    /// The time is a promise. A file can be on a disk that no longer answers, and the request must not wait for it.
    public static func gather(for event: HookEvent, within time: Duration = .milliseconds(200)) -> [FileFacts] {
        let places = places(in: event)
        guard !places.isEmpty else { return [] }
        let found = OSAllocatedUnfairLock(initialState: [FileFacts]())
        let isDone = DispatchSemaphore(value: 0)
        let folder = event.cwd
        Thread.detachNewThread {
            // A file that is only in the cloud stays there.
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            for place in places.prefix(maxFiles) {
                guard let path = absolute(place.path, in: folder) else { break }
                let facts = look(at: place, path: path)
                found.withLock { $0 += facts }
            }
            isDone.signal()
        }
        _ = isDone.wait(timeout: .now() + time / .seconds(1))
        return found.withLock { $0 }
    }

    // MARK: What to look for

    private struct Place {
        enum Wanted {
            case nothing
            case text(String, isEverywhere: Bool)
            case hunks([Patch.Hunk])
        }

        let path: String
        var wanted = Wanted.nothing
    }

    private static func places(in event: HookEvent) -> [Place] {
        let call = ToolCall(agent: event.agent, payload: event.payload)
        guard let tool = call.name, let input = call.input else { return [] }
        if event.agent == .codex, tool == "apply_patch" {
            guard let patch = input["command"]?.string.flatMap(Patch.init) else { return [] }
            return patch.files.flatMap { file in
                let place = Place(path: file.path, wanted: file.hunks.isEmpty || file.action != .update ? .nothing : .hunks(file.hunks))
                return [place] + (file.target.map { [Place(path: $0)] } ?? [])
            }
        }
        guard let edit = EditTool(tool, of: event.agent), let path = input[edit.path]?.string else { return [] }
        guard let old = edit.old.flatMap({ input[$0]?.string }), !old.isEmpty else { return [Place(path: path)] }
        return [Place(path: path, wanted: .text(old, isEverywhere: input["replace_all"] == .bool(true)))]
    }

    /// - Returns: `nil` for "~" as well: which home folder the agent means is not known.
    private static func absolute(_ path: String, in folder: String?) -> String? {
        if path.hasPrefix("/") { return path }
        guard let folder, folder.hasPrefix("/"), !path.isEmpty, !path.hasPrefix("~") else { return nil }
        return folder + "/" + path
    }

    // MARK: Looking

    private static func look(at place: Place, path: String) -> [FileFacts] {
        let real = destination(of: path)
        var info = stat()
        let exists = stat(path, &info) == 0
        func fact(line: Int? = nil, matches: Int? = nil) -> FileFacts {
            FileFacts(path: place.path, realPath: real, exists: exists, line: line, matches: matches)
        }
        switch place.wanted {
        case .nothing:
            return [fact()]
        case .text(let old, let isEverywhere):
            guard let text = contents(of: path) else { return [fact()] }
            let (line, count) = find(withoutReturns(Array(old.utf8)), in: text, countingAll: isEverywhere)
            return [fact(line: line, matches: isEverywhere && count > 0 ? count : nil)]
        case .hunks(let hunks):
            let lines = contents(of: path).map { text in
                var lines = text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
                if lines.last?.isEmpty == true { lines.removeLast() }
                return lines
            }
            guard let lines else { return hunks.map { _ in fact() } }
            var start = 0
            return hunks.map { hunk in
                guard let place = find(hunk, in: lines, from: start) else { return fact() }
                start = place + hunk.old.count
                return fact(line: place + 1)
            }
        }
    }

    /// Follows links also where nothing is yet: writing to such a link makes the file it leads to.
    private static func destination(of path: String, depth: Int = 0) -> String? {
        if let known = realpath(path, nil) {
            defer { free(known) }
            return String(cString: known)
        }
        guard depth < 32, let slash = path.lastIndex(of: "/") else { return nil }
        let parent = slash == path.startIndex ? "/" : String(path[..<slash])
        let name = String(path[path.index(after: slash)...])
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
            return destination(of: target.hasPrefix("/") ? target : parent + "/" + target, depth: depth + 1)
        }
        guard path != "/", let folder = destination(of: parent, depth: depth + 1) else { return nil }
        return name.isEmpty ? folder : (folder == "/" ? "" : folder) + "/" + name
    }

    /// `nil` for anything but a normal file of a normal size. Opening others can wait forever or do something.
    private static func contents(of path: String) -> [UInt8]? {
        let maxBytes = 2 * 1024 * 1024
        func isNormal(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFREG && info.st_size <= maxBytes }
        var info = stat()
        guard stat(path, &info) == 0, isNormal(info) else { return nil }
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        // It may be another one by now.
        guard fstat(file, &info) == 0, isNormal(info) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        var count = 0
        while count < bytes.count {
            let read = bytes.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress! + count, $0.count - count) }
            guard read >= 0 else { return nil }
            if read == 0 { break }
            count += read
        }
        return withoutReturns(Array(bytes.prefix(count)))
    }

    /// Agents do not see how the lines of a file end, and look for a text without regard to it.
    private static func withoutReturns(_ text: [UInt8]) -> [UInt8] {
        let (new, back) = (UInt8(ascii: "\n"), UInt8(ascii: "\r"))
        guard text.contains(back) else { return text }
        return text.indices.filter { text[$0] != back || $0 + 1 == text.count || text[$0 + 1] != new }.map { text[$0] }
    }

    private static func find(_ old: [UInt8], in text: [UInt8], countingAll: Bool) -> (line: Int?, count: Int) {
        text.withUnsafeBytes { text in
            var line: Int?
            var (start, count) = (0, 0)
            while start < text.count, let found = memmem(text.baseAddress! + start, text.count - start, old, old.count) {
                let place = UnsafeRawPointer(found) - text.baseAddress!
                line = line ?? text[..<place].count { $0 == UInt8(ascii: "\n") } + 1
                count += 1
                guard countingAll else { break }
                start = place + old.count
            }
            return (line, count)
        }
    }

    /// The way Codex does it, except for the places where it takes lines that are only nearly the same.
    private static func find(_ hunk: Patch.Hunk, in lines: [ArraySlice<UInt8>], from start: Int) -> Int? {
        func find(_ wanted: [String], from start: Int) -> Int? {
            let wanted = wanted.map { Array($0.utf8)[...] }
            guard !wanted.isEmpty, lines.count - wanted.count >= start else { return nil }
            return (start...lines.count - wanted.count).first { lines[$0..<$0 + wanted.count].elementsEqual(wanted) }
        }
        var start = start
        if let header = hunk.header, header.hasPrefix("@@ ") {
            guard let place = find([String(header.dropFirst(3))], from: start) else { return nil }
            start = place + 1
        }
        let old = hunk.old
        return find(old, from: hunk.isAtEnd ? max(start, lines.count - old.count) : start)
    }
}

import Foundation
import os

/// What the bridge found out about a file that a request changes.
public struct FileFacts: Codable, Sendable, Equatable {
    /// As the request has it.
    public let path: String
    /// Where writing to it really goes, links followed. `nil` when that is not known, and then it could be any file.
    public internal(set) var realPath: String?
    public internal(set) var exists: Bool?
    /// Where the old text starts, counted from 1. In a patch one for every part of the change to this file.
    public internal(set) var lines: [Int?]
    /// How often the old text is there, when all of them are replaced.
    public internal(set) var matches: Int?
    /// Whether the change can turn a line at the start of a skill into one with more rights. `nil` when that is not known.
    public internal(set) var mayChangeRights: Bool?

    public var line: Int? { lines.first ?? nil }

    public init(path: String, realPath: String?, exists: Bool?, lines: [Int?], matches: Int?, mayChangeRights: Bool? = nil) {
        self.path = path
        self.realPath = realPath
        self.exists = exists
        self.lines = lines
        self.matches = matches
        self.mayChangeRights = mayChangeRights
    }
}

extension FileFacts {
    /// Reading more of them would take longer than the request may wait.
    private static let maxRead = 50

    /// In the order of the request; for a file of a patch that moves, one more for its new name. `Diff.lines(patch:facts:)`
    /// counts on it.
    ///
    /// The time is a promise. A file can be on a disk that no longer answers, and the request must not wait for it. Every
    /// file is named all the same, so that the app can tell what is not known from what is harmless.
    public static func gather(for event: HookEvent, within time: Duration = .milliseconds(200)) -> [FileFacts] {
        let places = places(in: event)
        guard !places.isEmpty else { return [] }
        let found = OSAllocatedUnfairLock(initialState: places.map { place in
            var facts = FileFacts(path: place.path, realPath: nil, exists: nil, lines: [], matches: nil)
            if case .all = place.wanted { facts.mayChangeRights = false }
            return facts
        })
        let isDone = DispatchSemaphore(value: 0)
        let folder = event.cwd
        Thread.detachNewThread {
            // A file that is only in the cloud stays there.
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            // Where a change goes decides whether it is dangerous. The numbers are only good to have.
            for (index, place) in places.enumerated() {
                guard let path = absolute(place.path, in: folder) else { continue }
                var info = stat()
                let exists = stat(path, &info) == 0
                // A file with several names is known under this one only.
                let hasOtherNames = exists && info.st_mode & S_IFMT == S_IFREG && info.st_nlink > 1
                // Agents may cut off blanks, so which file is meant would be a guess.
                let real = hasOtherNames || place.path.hasBlankEnds ? nil : agreedDestination(of: path)
                found.withLock {
                    $0[index].exists = exists
                    $0[index].realPath = real
                }
            }
            for (index, place) in places.enumerated().prefix(maxRead) {
                guard let path = absolute(place.path, in: folder), let (lines, matches, mayChangeRights) = look(for: place.wanted, in: path) else { continue }
                found.withLock {
                    $0[index].lines = lines
                    $0[index].matches = matches
                    $0[index].mayChangeRights = mayChangeRights
                }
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
            /// The request has all of the new text.
            case all
            case text(String, new: String?, isEverywhere: Bool)
            case hunks([Patch.Hunk])
        }

        let path: String
        var wanted = Wanted.nothing
    }

    private static func places(in event: HookEvent) -> [Place] {
        let call = ToolCall(agent: event.agent, payload: event.payload)
        guard let tool = call.name, let input = call.input else { return [] }
        if event.agent == .codex, tool == "apply_patch" {
            // The app does not show longer ones.
            guard let text = input["command"]?.string, text.utf8.count <= PermissionRequest.maxBytes else { return [] }
            let places = Patch(text)?.files.flatMap { file in
                [Place(path: file.path, wanted: file.action == .update ? .hunks(file.hunks) : .all)] + (file.target.map { [Place(path: $0)] } ?? [])
            } ?? []
            // Those that Codex may see in it and we do not.
            let known = Set(places.map(\.path))
            return places + Patch.possibleFiles(in: text).filter { !known.contains($0) }.map { Place(path: $0) }
        }
        guard let edit = EditTool(tool, of: event.agent), let path = input[edit.path]?.string else { return [] }
        guard let name = edit.old else { return [Place(path: path, wanted: edit.isWholeFile ? .all : .nothing)] }
        guard let old = input[name]?.string, !old.isEmpty else { return [Place(path: path, wanted: .all)] }
        return [Place(path: path, wanted: .text(old, new: input[edit.new]?.string, isEverywhere: input["replace_all"] == .bool(true)))]
    }

    /// - Returns: `nil` for "~" as well: which home folder the agent means is not known.
    private static func absolute(_ path: String, in folder: String?) -> String? {
        if path.startsAtRoot { return path }
        guard let folder, folder.startsAtRoot, !path.isEmpty, !path.hasPrefix("~") else { return nil }
        return folder + "/" + path
    }

    // MARK: Looking

    private static func look(for wanted: Place.Wanted, in path: String) -> (lines: [Int?], matches: Int?, mayChangeRights: Bool?)? {
        switch wanted {
        case .nothing, .all:
            return nil
        case .text(let old, let new, let isEverywhere):
            guard let text = contents(of: path) else { return nil }
            let old = withoutReturns(Array(old.utf8)), places = find(old, in: text, all: isEverywhere)
            guard let first = places.first else { return nil }
            let line = text[..<first].count { $0 == UInt8(ascii: "\n") } + 1
            let mayChange = new.map { new in
                var after = replace(places, old.count, in: text, with: Array(new.utf8))
                // Claude Code takes the end of the line along with the last text on it.
                if new.isEmpty { after.append(contentsOf: [UInt8(ascii: "\n")] + replace(places, old.count, in: text, with: [], andLineEnd: true)) }
                return mayChangeRights(from: text, to: after, at: line)
            }
            return ([line], isEverywhere ? places.count : nil, mayChange)
        case .hunks(let hunks):
            guard !hunks.isEmpty, let text = contents(of: path) else { return nil }
            var lines = text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            if lines.last?.isEmpty == true { lines.removeLast() }
            var start = 0
            var after: [ArraySlice<UInt8>] = []
            let found = hunks.map { hunk -> Int? in
                guard let place = find(hunk, in: lines, from: start) else { return nil }
                after += lines[start..<place] + hunk.lines.filter { $0.kind != .removed }.map { Array($0.text.utf8)[...] }
                start = place + hunk.old.count
                return place + 1
            }
            after += lines[start...]
            guard let first = found.first, let first, !found.contains(nil) else { return (found, nil, nil) }
            return (found, nil, mayChangeRights(from: text, to: Array(after.joined(separator: [UInt8(ascii: "\n")])), at: first))
        }
    }

    /// Whether the change starts in the lines between "---" and "---". It can turn one of them into another, or make the text
    /// below a part of them. Without such lines they could begin with the first one.
    private static func mayChangeRights(from before: [UInt8], to after: [UInt8], at line: Int) -> Bool {
        let lines = before.split(separator: UInt8(ascii: "\n"), maxSplits: line - 1, omittingEmptySubsequences: false).prefix(line - 1)
        let header = lines.drop { line in line.allSatisfy { $0.isBlank || "\u{FEFF}".utf8.contains($0) } }
        func isEnd(_ line: ArraySlice<UInt8>) -> Bool { line.starts(with: "---".utf8) && line.dropFirst(3).allSatisfy(\.isBlank) }
        if let first = header.first, !first.starts(with: "---".utf8) || header.dropFirst().contains(where: isEnd) { return false }
        return Rights.areGiven(in: before) || Rights.areGiven(in: after)
    }

    private static func replace(_ places: [Int], _ count: Int, in text: [UInt8], with new: [UInt8], andLineEnd: Bool = false) -> [UInt8] {
        var result: [UInt8] = []
        var start = 0
        for place in places {
            result += text[start..<max(start, place)] + new
            start = place + count
            if andLineEnd, start < text.count, text[start] == "\n" { start += 1 }
        }
        return result + text[start...]
    }

    /// The system follows a link before it goes up to the folder above, agents often cross out both first. Where these two
    /// are different files, nobody knows which one is meant. That goes for the path and for every link on the way.
    private static func agreedDestination(of path: String) -> String? {
        var links = 0
        return agreedDestination(of: path, links: &links)
    }

    private static func agreedDestination(of path: String, links: inout Int) -> String? {
        var parts: [Substring] = []
        for part in path.utf8.split(separator: UInt8(ascii: "/")).map(Substring.init) where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        guard let real = destination(of: path), real == destination(of: "/" + parts.joined(separator: "/")) else { return nil }
        var place = ""
        for part in parts {
            place += "/" + part
            guard let next = target(ofLink: place) else { continue }
            links += 1
            // As many as the system follows.
            guard links <= 32, let end = agreedDestination(of: next, links: &links), end == destination(of: place) else { return nil }
        }
        return real
    }

    /// - Returns: `nil` when it is no link.
    private static func target(ofLink path: String) -> String? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
        return target.startsAtRoot ? target : folder(of: path) + "/" + target
    }

    private static func folder(of path: String) -> String {
        path.utf8.lastIndex(of: UInt8(ascii: "/")).map { String(path[..<$0]) } ?? ""
    }

    /// Follows links also where nothing is yet: writing to such a link makes the file it leads to.
    private static func destination(of path: String, depth: Int = 0) -> String? {
        if let known = realpath(path, nil) {
            defer { free(known) }
            return String(cString: known)
        }
        guard depth < 32, let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return nil }
        if let target = target(ofLink: path) { return destination(of: target, depth: depth + 1) }
        let name = String(path[path.utf8.index(after: slash)...])
        // Up from a folder that is not there leads anywhere.
        guard path != "/", name != "..", let parent = destination(of: slash == path.startIndex ? "/" : folder(of: path), depth: depth + 1) else { return nil }
        return name.isEmpty ? parent : (parent == "/" ? "" : parent) + "/" + name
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

    private static func find(_ old: [UInt8], in text: [UInt8], all: Bool) -> [Int] {
        text.withUnsafeBytes { text in
            var places: [Int] = []
            var start = 0
            while start < text.count, let found = memmem(text.baseAddress! + start, text.count - start, old, old.count) {
                places.append(UnsafeRawPointer(found) - text.baseAddress!)
                guard all else { break }
                start = places[places.count - 1] + old.count
            }
            return places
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

extension String {
    /// By byte: with an accent after it, "/" is another character to Swift.
    var startsAtRoot: Bool { utf8.first == UInt8(ascii: "/") }

    fileprivate var hasBlankEnds: Bool {
        [unicodeScalars.first, unicodeScalars.last].contains { $0.map { $0.properties.isWhitespace || $0 == "\u{FEFF}" } ?? true }
    }
}

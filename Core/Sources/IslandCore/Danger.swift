import Foundation

/// Why a request has to be held to be allowed.
///
/// Judged by the command or the file names that are shown, never by what the agent says about them. This is a help for
/// the eye and no guarantee: what a script does inside is not looked at.
public struct Danger: Sendable, Equatable {
    /// The worst first.
    public enum Reason: Int, Sendable, CaseIterable {
        case wipesDisk, deletes, discards, runsUnseen, administrator, publishes, specialFile, rights, unknownProgram, unknownFile
    }

    public let reason: Reason
    /// What in the headline makes it dangerous; all of it when the place is not known.
    public let parts: [Range<String.Index>]
    /// The words that were found, for when they are out of sight. At most 60 characters.
    public let excerpt: String
    /// The headline does not show it: one of the files of a patch, or where a link leads.
    public let isOutOfSight: Bool
}

extension Danger.Reason {
    /// Shown in place of the agent's explanation.
    public var warning: String {
        switch self {
        case .deletes: "Deletes for good, past the Trash"
        case .discards: "Throws away changes that are not committed"
        case .publishes: "Sends commits or a release to the server"
        case .administrator: "Runs with administrator rights"
        case .rights: "Changes who may open or run files"
        case .wipesDisk: "Can wipe a disk"
        case .runsUnseen: "Runs a script nobody has looked at"
        case .unknownProgram: "Hides which program runs"
        case .unknownFile: "Could not check where this file leads"
        case .specialFile: "Changes a file that runs by itself or gives agents more rights"
        }
    }
}

extension Danger {
    /// - Parameters:
    ///   - headline: the command as the panel shows it
    ///   - positions: where bytes of the command are found in the headline
    init?(command: String, in folder: String?, headline: String, positions: ([Int]) -> [Int]) {
        // Nobody can write a sign that we use for something unknown.
        let bytes = command.utf8.map { ShellWord.Unknown.contains($0) ? ShellWord.Unknown.replacement : $0 }
        var search = DangerSearch(folder: folder)
        search.look(at: bytes)
        search.finish(bytes.count)
        guard let worst = search.found.min(by: { $0.reason.rawValue < $1.reason.rawValue }) else { return nil }

        reason = worst.reason
        isOutOfSight = false
        excerpt = worst.ranges.merged(in: bytes).map { String(decoding: bytes[$0], as: UTF8.self).visibleLine }
            .joined(separator: " … ").shortened(keepingEnd: false)

        // Nobody looks at more of them, and drawing thousands would take its time.
        let ranges = (worst.ranges + search.found.prefix(50).flatMap(\.ranges)).merged(in: bytes)
        let ends = positions(ranges.flatMap { [$0.lowerBound, $0.upperBound] })
        let start = headline.utf8.startIndex
        parts = stride(from: 0, to: ends.count, by: 2).map {
            headline.utf8.index(start, offsetBy: ends[$0])..<headline.utf8.index(start, offsetBy: ends[$0 + 1])
        }
    }

    /// A file nobody could follow to where it leads is held like a special one.
    /// - Parameters:
    ///   - deleted: those of the files that will be gone
    ///   - text: what the files are given
    init?(
        editing files: [String], deleted: [String] = [], text: String, isPatch: Bool, facts: [FileFacts], in folder: String?, headline: String
    ) {
        let givesRights = Rights.areGiven(in: text.utf8)
        func special(_ files: [String]) -> String? {
            files.first { file in
                if SpecialFiles.contain(file, from: [folder]) { return true }
                guard SpecialFiles.mayGiveRights(file, from: [folder]) else { return false }
                // The key can be in the file already, and only what follows it is new.
                let known = facts.filter { $0.path == file || $0.realPath == file }
                return givesRights || known.isEmpty || known.contains { $0.mayChangeRights ?? true }
            }
        }
        let followed = Set(facts.filter { $0.realPath != nil }.map(\.path))
        let file: String
        if let named = special(files) {
            (reason, file, isOutOfSight) = (.specialFile, named, isPatch)
        } else if let real = special(facts.compactMap(\.realPath)) {
            (reason, file, isOutOfSight) = (.specialFile, real, true)
        } else if let unknown = files.first(where: { !followed.contains($0) }) {
            (reason, file, isOutOfSight) = (.unknownFile, unknown, isPatch)
        } else if let gone = deleted.first {
            (reason, file, isOutOfSight) = (.deletes, gone, isPatch)
        } else {
            return nil
        }
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = file.visibleLine.shortened(keepingEnd: true)
    }

    /// A command that is not even text.
    init(unreadable headline: String) {
        reason = .unknownProgram
        isOutOfSight = false
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = headline.shortened(keepingEnd: false)
    }

    static func isFound(in command: String, folder: String?) -> Bool {
        Danger(command: command, in: folder, headline: command) { $0 } != nil
    }

    /// Whether a command that starts like this could be a dangerous one, or start any program.
    ///
    /// There is no end to the options and subcommands that do, so it is the other way round: what is not known not to counts as that.
    static func couldFollow(prefix: String) -> Bool {
        let words = prefix.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard words.count > 1, words.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && $0.utf8.allSatisfy(isPlain) }),
              harmlessStarts[words[0]]?.contains(words[1]) == true else { return true }
        // Without a script of that name "npm run env program" starts the program.
        if words[1] == "run", words.count == 2 || words[2] == "env" { return true }
        return isFound(in: prefix, folder: nil)
    }

    private static func isPlain(_ byte: UInt8) -> Bool { byte.isNamePart || "./:@%+=,-".utf8.contains(byte) }

    /// What may go on in any way. Scripts and tests of the project are its own code, which is read and changed in the project.
    /// Not here for a reason: "yarn run" starts any installed program, "go test" and "cargo test" one named in an option,
    /// "npm install" and "npm init" fetch one, "git log" writes to the file after "--output".
    private static let harmlessStarts: [String: Set<String>] = [
        "npm": ["run", "test"], "pnpm": ["run", "test"], "yarn": ["test"], "swift": ["build", "test"], "git": ["add", "commit"],
    ]
}

private extension String {
    func shortened(keepingEnd: Bool) -> String {
        guard count > 60 else { return self }
        return keepingEnd ? "…" + suffix(59) : prefix(59) + "…"
    }
}

private extension [Range<Int>] {
    /// In order, and as one where only blanks are between them.
    func merged(in bytes: [UInt8]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) {
            if let last = result.last, last.upperBound >= range.lowerBound || bytes[last.upperBound..<range.lowerBound].allSatisfy(\.isBlank) {
                result[result.count - 1] = last.lowerBound..<Swift.max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }
}

extension UInt8 {
    var isBlank: Bool { self == 32 || self == 9 || self == 10 }
}

// MARK: Files

/// Files that run by themselves later, or give an agent more rights.
enum SpecialFiles {
    private static let names: Set<String> = [
        ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".profile", ".envrc", ".gitconfig",
        ".mcp.json", ".claude.json",
    ]
    /// With everything in them, wherever they are.
    private static let folders = [
        ".ssh", ".config/fish", ".config/git", ".git/hooks", ".husky", ".claude/hooks", ".claude/plugins", ".codex/rules", ".gemini",
        "library/launchagents", "library/launchdaemons", "application support/agentisland",
    ].map { $0.split(separator: "/").map(String.init) }
    private static let files = [[".git", "config"], [".codex", "config.toml"], [".codex", "hooks.json"], [".agents", "hooks.json"]]

    /// - Parameters:
    ///   - starts: where a path may start that does not start at the root
    ///   - isPattern: "*", "?" and "[…]" stand for something else
    static func contain(_ path: String, from starts: [String?], isPattern: Bool = false) -> Bool {
        starts.contains { isSpecial(resolve(path, from: $0).map { Part($0, isPattern: isPattern) }) }
    }

    /// The folder a "cd" leads to.
    static func path(_ path: String, from folder: String?) -> String {
        let isAbsolute = path.startsAtRoot || path.hasPrefix("~") || folder?.startsAtRoot ?? false
        return (isAbsolute ? "/" : "") + resolve(path, from: folder).joined(separator: "/")
    }

    /// Skills, commands and subagents of Claude Code. Most are only texts, but in their first lines they can ask for rights.
    static func mayGiveRights(_ path: String, from starts: [String?], isPattern: Bool = false) -> Bool {
        starts.contains { start in
            let parts = resolve(path, from: start).map { Part($0, isPattern: isPattern) }
            return zip(parts, parts.dropFirst()).contains { $0.matches(".claude") && ["skills", "commands", "agents"].contains(where: $1.couldBe) }
        }
    }

    /// Whether a file of this name is special wherever it is.
    static func isSpecialName(_ name: Substring) -> Bool { names.contains(fold(name)) }

    private static func resolve(_ path: String, from folder: String?) -> [String] {
        var full = path
        if path == "~" || path.utf8.starts(with: "~/".utf8) {
            full = NSHomeDirectory() + String(path.unicodeScalars.dropFirst())
        } else if !path.startsAtRoot, let folder {
            full = folder + "/" + path
        }
        var parts: [String] = []
        // By byte: with an accent after it, "/" is another character to Swift.
        for part in full.utf8.split(separator: UInt8(ascii: "/")).map(Substring.init) where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(fold(part)) }
        }
        // The same disk under its other names.
        if parts.starts(with: ["system", "volumes", "data"]) { parts.removeFirst(3) }
        if parts.first == "volumes" { parts.removeFirst(min(2, parts.count)) }
        return parts
    }

    /// Without regard to case, like the disk of nearly every Mac. To it "ſ" is an "s" and "ﬁ" is "fi".
    static func fold(_ name: Substring) -> String {
        name.utf8.allSatisfy { $0 < 128 } ? name.lowercased() : name.folding(options: .caseInsensitive, locale: nil)
    }

    /// One name in a path, of which not all may be known.
    private struct Part {
        let text: String
        let isPattern: Bool
        /// Nothing of it is known. It could be anything, and saying so each time would help nobody.
        let isUnknown: Bool
        /// With "*" for everything that is not known.
        private let whole: String
        private let flags: Int32

        init(_ text: String, isPattern: Bool) {
            guard text.utf8.contains(where: ShellWord.Unknown.contains) else {
                // In a pattern "*" does not stand for the "." at the start.
                (self.text, whole, self.isPattern, isUnknown, flags) = (text, text, isPattern, false, FNM_NOESCAPE | FNM_PERIOD)
                return
            }
            var bytes = Array(text.utf8)
            isUnknown = bytes.allSatisfy { ShellWord.Unknown.contains($0) || $0 == "*" || $0 == "?" }
            func filled(_ bytes: [UInt8]) -> String {
                String(decoding: bytes.map { ShellWord.Unknown.contains($0) ? UInt8(ascii: "*") : $0 }, as: UTF8.self)
            }
            whole = filled(bytes)
            // The same goes for "$name.json", which could be ".mcp.json". But without a name it is ".json".
            let rest = bytes.drop(while: ShellWord.Unknown.contains)
            if rest.first.map({ $0 == "." }) ?? false { bytes = Array(rest) }
            self.isPattern = isPattern || bytes.contains(where: ShellWord.Unknown.contains)
            self.text = filled(bytes)
            flags = FNM_NOESCAPE
        }

        func matches(_ name: String) -> Bool {
            if isUnknown { return false }
            return isPattern ? fnmatch(text, name, flags) == 0 : text == name
        }

        /// In a folder like ".claude" it is worth saying that it could be this one.
        func couldBe(_ name: String) -> Bool { isUnknown || matches(name) || flags & FNM_PERIOD == 0 && fnmatch(whole, name, flags) == 0 }
    }

    private static func isSpecial(_ parts: [Part]) -> Bool {
        guard let first = parts.first, let name = parts.last else { return false }
        if name.isPattern ? names.contains(where: name.matches) : names.contains(name.text) { return true }
        if first.matches("etc") || first.text == ".vol" || parts.count > 1 && first.matches("private") && parts[1].matches("etc") { return true }
        if parts.count > 1 {
            let parent = parts[parts.count - 2]
            if files.contains(where: { parent.matches($0[0]) && name.couldBe($0[1]) }) { return true }
            if parent.matches(".claude") {
                if name.text.hasPrefix("settings"), name.text.hasSuffix(".json") { return true }
                if name.couldBe("settings.json") || name.couldBe("settings.local.json") { return true }
            }
        }
        return folders.contains { folder in
            parts.indices.contains { start in
                parts.count - start >= folder.count && zip(parts[start...], folder).allSatisfy { $0.matches($1) }
            }
        }
    }
}

// MARK: Commands

private struct DangerSearch {
    private(set) var found: [(reason: Danger.Reason, ranges: [Range<Int>])] = []

    // There are limits to what is followed. What is beyond them counts as unknown, and never as harmless.

    /// What each variable may hold. `nil` stands for a value that is not known.
    private var variables: [String: [ShellWord?]] = [:]
    /// Those that may hold more than that.
    private var unsure: Set<String> = []
    /// Not every value of the variables in this command is tried.
    private var isUnsure = false
    /// What a shell splits the values of variables at, apart from blanks.
    private var separators: Set<UInt8> = []
    /// Where a path may start: the agent's folder and those the command changes to.
    private var folders: [String?]
    private var foldersArePatterns = false
    private var foldersAreUnsure = false
    /// The work done so far. A few hundred bytes can stand for a great many commands.
    private var steps = 0
    private var isExhausted: Bool { steps > 20_000 }
    /// How many bytes variables may still put into words, for the same reason.
    private var budget = 1_000_000
    /// Helpers within helpers.
    private var depth = 0
    /// Names the command gives a meaning of its own. What is known about a program does not go for them.
    private var redefined: Set<String> = []
    /// Some of it could not be read, so there may be more of them.
    private var isDoubtful = false

    init(folder: String?) {
        folders = [folder]
        for (name, value) in [("HOME", "~"), ("PWD", folder ?? "."), ("SHELL", "/bin/zsh")] {
            var word = ShellWord()
            word.bytes = Array(value.utf8)
            word.places = word.bytes.map { _ in 0 }
            variables[name] = [word]
        }
    }

    /// - Parameters:
    ///   - places: where each byte stands in the command the panel shows; `nil` when this is that command.
    ///   - input: what is given to the shell that runs it, and so to every command in it that has no input of its own
    mutating func look(at bytes: [UInt8], places: [Int]? = nil, level: Int = 0, input: ShellCommand.Input = .none) {
        var parser = ShellParser(bytes, places: places, level: level)
        parser.parse()
        redefined.formUnion(parser.functions)
        if !parser.isUnderstood { isDoubtful = true }
        for command in parser.commands {
            if case .none = command.input { command.input = input }
            look(at: command, level: level)
        }
        // What cannot be read is not harmless for that.
        if !parser.isUnderstood || isExhausted {
            search(bytes, places: places, isCode: false)
            searchNames(in: bytes, places: places)
        }
        if parser.isTooDeep {
            let places = places ?? Array(bytes.indices)
            if let first = places.min(), let last = places.max() { add(.unknownProgram, [first..<last + 1]) }
        }
    }

    mutating func finish(_ count: Int) {
        if isExhausted { add(.unknownProgram, [0..<count]) }
    }

    private mutating func look(at command: ShellCommand, level: Int) {
        // "A=b program" sets it for that program only.
        let new = command.words.isEmpty ? [] : command.assignments.map(\.name).filter { variables[$0] == nil }
        defer { new.forEach { learn($0, nil) } }
        for (name, value) in command.assignments { set(name, to: value, level: level) }
        if let (name, values) = command.loop {
            for value in values {
                for choice in choices(for: [value]) {
                    if choice == nil { unsure.insert(name) }
                    for word in resolve(value, choice: choice) { learn(name, word) }
                }
            }
        }
        let outer = isUnsure
        for choice in choices(for: command.words + command.targets) where !isExhausted {
            steps += 1
            isUnsure = outer || choice == nil
            var words: [[ShellWord]] = [], targets: [ShellWord] = []
            for word in command.words { words.append(resolve(word, choice: choice)) }
            for word in command.targets { targets += resolve(word, choice: choice) }
            runLookedUp(words.flatMap(\.self), input: command.input, level: level)
            let text = command.isAppending ? nil : output(of: words.flatMap(\.self), command.input)
            targets.forEach { write(to: $0, text: text) }
            // "$A rm": whether A was really set is not known, and without it this is "rm".
            for (index, word) in command.words.enumerated() {
                guard !isExhausted, word.firstQuoted == nil, word.isUnknown, word.variables.allSatisfy({ $0.name != nil }) else { break }
                run(words[(index + 1)...].flatMap(\.self), input: command.input, level: level)
            }
        }
        isUnsure = outer
    }

    /// Runs a command after putting the name in the place of "$(command -v name)".
    private mutating func runLookedUp(_ words: [ShellWord], input: ShellCommand.Input, level: Int) {
        let found = words.map { lookedUp($0) }
        guard found.contains(where: { $0 != nil }) else { return run(words, input: input, level: level) }
        run(zip(words, found).map { $1 ?? $0 }, input: input, level: level)
        // One that is not there leaves nothing behind, unless it is in quotes.
        let gaps = words.indices.filter { found[$0] != nil && words[$0].variables[0].isQuoted == false }
        if gaps.count > 16 { add(.unknownProgram, words[gaps[0]]) }
        for count in gaps.indices.prefix(16) where !isExhausted {
            let missing = Set(gaps[...count])
            run(words.indices.filter { !missing.contains($0) }.map { found[$0] ?? words[$0] }, input: input, level: level)
        }
    }

    /// - Returns: "python3" for "$(command -v python3)", and `nil` for everything else.
    private func lookedUp(_ word: ShellWord) -> ShellWord? {
        guard word.bytes.count == 1, let output = word.variables.first?.output, !output.isEmpty else { return nil }
        let programs = output.map { command -> ShellWord? in
            guard isPlain(command), let name = command.words.first.flatMap(Self.name) else { return nil }
            let words = command.words.dropFirst(), texts = words.map(\.text)
            let isLookup = switch name {
            case "which": texts.count == 1
            case "command": texts.count == 2 && texts[0] == "-v"
            case "type", "whence": texts.count == 2 && ["-p", "-P"].contains(texts[0])
            case "xcrun": texts.count > 1 && ["-f", "-find", "--find"].contains(texts[texts.count - 2])
            // "$(command -v uv || echo ~/bin/uv)"
            case "echo": texts.count == 1 && output.count > 1
            default: false
            }
            guard isLookup, let program = words.last, program.bytes.first != "-" else { return nil }
            return program
        }
        guard let program = programs[0], Set(programs.map { $0.flatMap(Self.name) }).count == 1, Self.name(of: program) != nil else { return nil }
        var result = program
        result.places = program.bytes.map { _ in word.places[0] }
        result.range = word.range
        return result
    }

    /// Whether all of it is known, and it is what it looks like.
    private func isPlain(_ command: ShellCommand) -> Bool {
        guard case .none = command.input else { return false }
        return isKnown(command)
    }

    private func isKnown(_ command: ShellCommand) -> Bool {
        guard let name = command.words.first.flatMap(Self.name), isItself(name) else { return false }
        return command.assignments.isEmpty && command.targets.isEmpty && command.words.allSatisfy { $0.isKnown && !$0.hasPattern }
    }

    /// Whether no function or alias has taken its place.
    private func isItself(_ name: String) -> Bool { !isDoubtful && !redefined.contains(name) }

    /// - Returns: `nil` unless all that is printed stands in the command as it is.
    private func output(of words: [ShellWord], _ input: ShellCommand.Input) -> [UInt8]? {
        guard let name = words.first.flatMap(Self.name), isItself(name) else { return nil }
        if name == "cat", words.count == 1, case .text(let text) = input { return text.isKnown ? text.bytes : nil }
        guard name == "echo" || name == "printf" else { return nil }
        // Any other word with a "-" is text, like the "---" at the start of a skill.
        let texts = words.dropFirst().drop { word in
            word.text == "--" && name == "printf" || word.bytes.count > 1 && word.bytes.first == "-" && word.text.dropFirst().allSatisfy("neE".contains)
        }
        let isPlain = texts.allSatisfy { word in
            // "\141" is an "a", and "%s" is another word.
            word.isKnown && !(name == "printf" && word.bytes.contains(UInt8(ascii: "%")))
                && zip(word.bytes, word.bytes.dropFirst()).allSatisfy { $0 != "\\" || $1 == "n" || $1 == "t" }
        }
        return isPlain ? Array(texts.map(\.bytes).joined(separator: [UInt8(ascii: " ")])) : nil
    }

    /// What a shell or another program reads, if all of it stands in the command.
    private func known(_ input: ShellCommand.Input) -> [ShellWord]? {
        switch input {
        case .none, .file: return nil
        case .text(let text): return [text]
        case .pipe(let source):
            guard let source, let name = source.words.first.flatMap(Self.name) else { return nil }
            if name == "cat", source.words.count == 1, case .text(let text) = source.input, text.isKnown, isItself(name),
                source.assignments.isEmpty, source.targets.isEmpty {
                return [text]
            }
            guard name == "echo" || name == "printf", isPlain(source) else { return nil }
            let words = source.words.dropFirst().drop { name == "echo" && ["-n", "-e", "-E"].contains($0.text) }
            // Both put something else in place of some signs.
            let isLiteral = words.allSatisfy { !$0.bytes.contains(UInt8(ascii: "\\")) && (name == "echo" || !$0.bytes.contains(UInt8(ascii: "%"))) }
            return isLiteral && (name == "echo" || words.count == 1) ? Array(words) : nil
        }
    }

    /// Whether this is the output of a program that prints settings for a shell, like "$(brew shellenv)".
    private func isSetup(_ word: ShellWord) -> Bool {
        guard word.bytes.count(where: { !$0.isBlank }) == 1, let output = word.variables.first?.output, output.count == 1, isPlain(output[0]),
              let name = output[0].words.first.flatMap(Self.name) else { return false }
        return KnownPrograms.isSetup(name, output[0].words.dropFirst().map(\.text))
    }

    // MARK: Variables

    /// Which of its values each variable has; `nil` when there are too many combinations to try.
    private typealias Choice = [String: Int]?

    private func choices(for words: [ShellWord]) -> [Choice] {
        var names = Set<String>()
        for word in words {
            for variable in word.variables {
                guard let name = variable.name, let values = variables[name] else { continue }
                if unsure.contains(name) { return [nil] }
                if values.count > 1 { names.insert(name) }
            }
        }
        var choices: [[String: Int]] = [[:]]
        for name in names {
            let count = variables[name]?.count ?? 0
            guard choices.count * count <= 256 else { return [nil] }
            choices = choices.flatMap { choice in (0..<count).map { choice.merging([name: $0]) { $1 } } }
        }
        return choices
    }

    private mutating func set(_ name: String, to value: ShellWord?, level: Int) {
        guard let value else { return learn(name, nil) }
        for choice in choices(for: [value]) {
            let word = resolve(value, choice: choice, splits: false).first ?? ShellWord()
            if choice == nil { unsure.insert(name) }
            if name == "IFS" { separators.formUnion(word.bytes) }
            learn(name, word)
            // Programs that other programs start, and files with more of them.
            if Self.programVariables.contains(name) { look(at: word.bytes, places: word.places, level: level + 1) }
            if Self.scriptVariables.contains(name), !["", "/dev/null"].contains(word.text) { add(.runsUnseen, word) }
            if name.hasPrefix("GIT_CONFIG_KEY") || name == "GIT_CONFIG_PARAMETERS" { add(.unknownProgram, word) }
        }
    }

    private static let programVariables: Set<String> = [
        "EDITOR", "VISUAL", "PAGER", "PSQL_EDITOR", "PSQL_PAGER", "PSQL_WATCH_PAGER", "GIT_EDITOR", "GIT_SEQUENCE_EDITOR", "GIT_PAGER", "GIT_SSH", "GIT_SSH_COMMAND", "GIT_EXTERNAL_DIFF",
        "GIT_ASKPASS", "GIT_PROXY_COMMAND", "SSH_ASKPASS", "PROMPT_COMMAND", "MANPAGER", "LESSOPEN", "LESSCLOSE", "BROWSER", "RUSTC_WRAPPER",
        "RUSTC_WORKSPACE_WRAPPER",
    ]
    private static let scriptVariables: Set<String> = [
        "BASH_ENV", "ZDOTDIR", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_TEMPLATE_DIR", "GIT_EXEC_PATH", "DYLD_INSERT_LIBRARIES",
    ]

    private mutating func learn(_ name: String, _ value: ShellWord?) {
        let known = variables[name, default: []]
        guard !known.contains(where: { known in value.map { known?.isSame(as: $0) ?? false } ?? (known == nil) }) else { return }
        guard known.count < 64 else { return _ = unsure.insert(name) }
        variables[name, default: []].append(value)
    }

    /// Puts the values of variables in their place. Like in a shell, one without quotes can become several words or none.
    private mutating func resolve(_ word: ShellWord, choice: Choice, splits: Bool = true) -> [ShellWord] {
        guard splits else { return substitute(word, choice: choice, splits: false) }
        guard let words = word.withoutBraces else {
            add(.unknownProgram, word)
            return [word]
        }
        return words.flatMap { substitute($0, choice: choice, splits: true) }
    }

    private mutating func substitute(_ word: ShellWord, choice: Choice, splits: Bool) -> [ShellWord] {
        guard word.variables.contains(where: { $0.name.map { variables[$0] != nil } ?? false }) else { return [word] }
        var result: [ShellWord] = []
        var current = word
        (current.bytes, current.places, current.variables) = ([], [], [])
        current.removeQuotes()
        var isOpen = word.firstQuoted != nil || !splits
        var variable = word.variables.makeIterator()
        for (byte, place) in zip(word.bytes, word.places) {
            guard ShellWord.Unknown.contains(byte), let known = variable.next() else {
                current.bytes.append(byte)
                current.places.append(place)
                isOpen = true
                continue
            }
            let values = known.name.flatMap { variables[$0] } ?? []
            let index = values.count == 1 ? 0 : known.name.flatMap { choice?[$0] }
            guard let index, let value = values[index], value.bytes.count <= budget else {
                // One that is only known outside of this command keeps its name.
                current.append(unknown: byte, name: values.isEmpty ? known.name : nil, isQuoted: known.isQuoted, at: place)
                isOpen = true
                continue
            }
            budget -= value.bytes.count
            let isSplit = splits && !known.isQuoted
            if value.hasPattern || isSplit && value.bytes.contains(where: { $0 == "*" || $0 == "?" || $0 == "[" }) { current.hasPattern = true }
            var inner = value.variables.makeIterator()
            for (byte, place) in zip(value.bytes, value.places) {
                if isSplit, byte.isBlank || separators.contains(byte) {
                    if isOpen { result.append(current) }
                    (current.bytes, current.places, current.variables, isOpen) = ([], [], [], false)
                    continue
                }
                current.bytes.append(byte)
                current.places.append(place)
                if ShellWord.Unknown.contains(byte), let next = inner.next() {
                    current.variables.append(.init(name: next.name, isQuoted: known.isQuoted, output: next.output))
                }
                isOpen = true
            }
        }
        if isOpen { result.append(current) }
        return result
    }

    private mutating func add(_ reason: Danger.Reason, _ words: ShellWord?...) { add(reason, words.compactMap { $0?.range }) }

    private mutating func add(_ reason: Danger.Reason, _ ranges: [Range<Int>]) {
        // Words that follow each other are one part.
        found.append((reason, ranges))
    }

    // MARK: Programs

    /// - Parameter words: a program and what it is given
    private mutating func run(_ words: [ShellWord], input: ShellCommand.Input, level: Int) {
        guard let program = words.first, !program.bytes.isEmpty, !isExhausted else { return }
        steps += 1 + words.count / 64
        guard depth < 20, let name = Self.name(of: program) else { return add(.unknownProgram, program) }
        depth += 1
        defer { depth -= 1 }
        let arguments = Array(words.dropFirst())
        /// The program and the options right after it.
        var withOptions: [Range<Int>] { [program.range] + arguments.prefix { $0.bytes.first == "-" }.map(\.range) }

        if let helper = Helper.all[name] { return help(helper, name, words, input: input, level: level) }
        if let acts = Act.all[name] { judge(acts, program, arguments) }
        if KnownPrograms.databases.contains(name) { database(name, program, arguments, input: input, level: level) }
        if let options = ProgramOptions.all[name] {
            for text in options.long.flatMap({ Self.values(of: options.letters.first, long: $0, isShort: !options.isOneDash, isOneDash: options.isOneDash, in: arguments) }) {
                let isAction = text.bytes.starts(with: "exec=".utf8)
                look(atText: [isAction ? text.dropping(5) : text], by: program, level: level)
            }
        }
        if ["npm", "pnpm", "yarn", "bun", "cargo", "uv", "poetry"].contains(name) { package(name, program, arguments) }
        if name == "npm" || name == "bun" { runScript(name, program, arguments, input: input, level: level) }
        if let runner = Runner.all[name], start(by: runner, program, arguments, input: input, level: level) { return }

        switch name {
        case "rm", "srm", "unlink", "shred", "rimraf", "remove-item", "dropdb",
             _ where name.hasPrefix("rimraf@"):
            add(.deletes, withOptions)
        case "chmod", "chown":
            add(.rights, withOptions)
        case "dd":
            add(.wipesDisk, program)
        case _ where name.hasPrefix("mkfs") || name.hasPrefix("newfs"):
            add(.wipesDisk, program)
        case "diskutil":
            let verbs = ["erase", "partition", "zerodisk", "randomdisk", "reformat", "deletevolume", "deletecontainer"]
            if let verb = arguments.first(where: { word in verbs.contains { word.text.lowercased().contains($0) } }) {
                add(.wipesDisk, program, verb)
            }
        case "git":
            git(program, arguments, level: level)
        case "gh":
            github(program, arguments)
        case "claude", "codex", "gemini":
            // Another program that it may start from now on.
            for start in starts(in: arguments, of: program) where ["mcp", "plugin", "plugins", "extensions"].contains(arguments[start].text) {
                let verbs = arguments[(start + 1)...].filter { $0.bytes.first != "-" }.prefix(3)
                let verb = verbs.first { $0.text.hasPrefix("add") || $0.text == "install" }
                if let verb { add(.specialFile, program, arguments[start], verb) }
            }
        case "crontab":
            // Behind a file "-l" means nothing, and the file is taken.
            let rest = arguments.first?.text == "-u" ? arguments.dropFirst(2) : arguments[...]
            if rest.map(\.text) != ["-l"] { add(.specialFile, withOptions) }
        case "launchctl":
            if let verb = arguments.first, ["load", "bootstrap", "submit", "enable"].contains(verb.text) { add(.specialFile, program, verb) }
        case "awk", "gawk", "mawk":
            let texts = arguments.map(\.text)
            if texts.contains(where: { $0.contains("system") || $0.contains("|") }) {
                for word in arguments { search(word.bytes, places: word.places, isCode: true) }
            }
            for (word, text) in zip(arguments, texts) where text.contains(">") { judgeNames(in: word) }
        case "find", "gfind":
            if let option = arguments.first(where: { $0.text == "-delete" }) { add(.deletes, program, option) }
            var rest = arguments[...]
            while let index = rest.firstIndex(where: { ["-exec", "-execdir", "-ok", "-okdir"].contains($0.text) }) {
                let command = rest[(index + 1)...].prefix { ![";", "+"].contains($0.text) }
                run(command, level: level)
                rest = rest[command.endIndex...]
            }
        case "fd", "fdfind":
            if let index = arguments.firstIndex(where: { ["-x", "-X", "--exec", "--exec-batch"].contains($0.text) }) {
                let rest = arguments[(index + 1)...]
                run(rest + (rest.contains { $0.bytes.contains { $0 == "{" } } ? [] : [Self.items(for: program)]), level: level)
            }
        case "sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh":
            shell(program, arguments, input: input, level: level)
        case "source", ".":
            if let file = arguments.first { script(file, by: program, input: input, level: level) }
        case "ssh", "scp", "sftp":
            for option in Self.values(of: "o", in: arguments) {
                let key = option.text.prefix { $0 != "=" && $0 != " " }
                let value = option.dropping(key.utf8.count)
                let isCommand = key.lowercased().hasSuffix("command")
                if isCommand { look(atText: [value.dropping(value.bytes.prefix { $0 == "=" || $0.isBlank }.count)], by: program, level: level) }
            }
            if name == "scp" { Self.values(of: "S", in: arguments).forEach { look(atText: [$0], by: program, level: level) } }
            guard name == "ssh" else { break }
            // There can be more options behind the host.
            let options = Helper(short: "bBcDeEFiIJLlmoOpPQRSwW", long: [])
            let rest = options.skip(in: Array(options.skip(in: arguments).rest.dropFirst())).rest
            if rest.isEmpty { return read(input, by: program, level: level) }
            look(atText: rest, by: program, input: input, level: level)
        case "pwsh", "powershell":
            powerShell(program, arguments, input: input, level: level)
        case "make", "gmake":
            for text in Self.values(of: "E", long: "eval", isShort: true, in: arguments) { search(text.bytes, places: text.places, isCode: true) }
            for (name, value, _) in arguments.compactMap(\.textAssignment) where name == "SHELL" || value.isKnown {
                look(at: value.bytes, places: value.places, level: level + 1)
            }
        case "cargo":
            // "target.x.runner = [\"program\"]" and the like.
            for text in Self.values(of: nil, long: "config", in: arguments) { search(text.bytes, places: text.places, isCode: true) }
        case _ where KnownPrograms.codeOptions.contains(name):
            for word in arguments { search(word.bytes, places: word.places, isCode: true) }
        case "mongosh", "mongo":
            for word in arguments + (known(input) ?? []) { searchStatements(in: word, calls: ["dropdatabase", "deletemany", "deleteone", "drop"]) }
        case "trap":
            if let text = arguments.first(where: { $0.bytes.first != "-" }) { look(atText: [text], by: program, level: level) }
        case "alias":
            for word in arguments {
                if let name = word.textAssignment?.name { redefined.insert(name) }
                if let value = word.textAssignment?.value { look(at: value.bytes, places: value.places, level: level + 1) }
            }
        case "export", "declare", "typeset", "local", "readonly":
            let command = ShellCommand(input: .none)
            command.assignments = arguments.compactMap(\.textAssignment).map { ($0.name, $0.value) }
            look(at: command, level: level)
        case "read", "mapfile", "readarray":
            for word in arguments where word.isKnown { learn(word.text, nil) }
        case "printf":
            for word in Self.values(of: "v", in: Array(arguments.prefix(2))) { learn(word.text, nil) }
        case "cd", "pushd":
            if let word = arguments.first(where: { $0.bytes.first != "-" }) { change(to: word) }
        case "apply_patch":
            var texts = arguments.map(\.text)
            if case .text(let text) = input { texts.append(text.text) }
            for file in texts.flatMap({ Patch.possibleFiles(in: $0) }) where isSpecial(file, isPattern: false) {
                add(.specialFile, program)
            }
            if texts.contains(where: { !Patch.deletedFiles(in: $0).isEmpty }) { add(.deletes, program) }
        default:
            if let language = Language(name) { return code(language, program, arguments, input: input) }
        }
        writer(name, program, arguments, level: level)
    }

    private mutating func run(_ words: ArraySlice<ShellWord>, level: Int) { run(Array(words), input: .none, level: level) }

    /// A program that starts another one.
    private mutating func help(_ helper: Helper, _ name: String, _ words: [ShellWord], input: ShellCommand.Input, level: Int) {
        let program = words[0], arguments = Array(words.dropFirst())
        if ["sudo", "doas", "su"].contains(name) { add(.administrator, program) }
        if name == "command", let option = arguments.first?.text, option.hasPrefix("-"), option.lowercased().contains("v") { return }
        if name == "su" {
            return Self.values(of: "c", long: "command", in: arguments).forEach { look(atText: [$0], by: program, input: input, level: level) }
        }
        let (rest, values, assignments) = helper.skip(in: arguments)
        // Should an option not be known here, what looks like its value is the program.
        for index in values where Self.name(of: arguments[index]) != nil {
            // Even a call that does nothing any more copies all the words behind it.
            if isExhausted { break }
            run(arguments[index...], level: level)
        }
        let options = Array(arguments.dropLast(rest.count))
        if name == "parallel" {
            let marks = marks(in: options, by: program) + [Array("{}".utf8)]
            return parallel(rest, marks: marks, by: program, input: input, level: level)
        }
        if helper.takesText { return rest.isEmpty ? read(input, by: program, level: level) : look(atText: rest, by: program, input: input, level: level) }

        let new = assignments.map(\.name).filter { variables[$0] == nil }
        defer { new.forEach { learn($0, nil) } }
        for (name, value) in assignments { set(name, to: value, level: level) }
        switch name {
        case "env", "genv":
            Self.values(of: "C", long: "chdir", in: options).forEach { change(to: $0) }
            for index in options.indices {
                guard let text = Self.values(of: "S", long: "split-string", in: Array(arguments[index...].prefix(2))).first else { continue }
                // Everything behind it belongs to the program in it, even "A=b".
                let isNext = index + 1 < arguments.count && text.range == arguments[index + 1].range
                return split(text, before: Array(arguments.dropFirst(index + (isNext ? 2 : 1))), by: program, input: input, level: level + 1)
            }
            run(rest, input: input, level: level)
        case "xargs", "gxargs":
            if !rest.isEmpty { run(withItems(rest, options: options, by: program)[...], level: level) }
        default:
            run(rest, input: input, level: level)
        }
    }

    /// What takes the place of a script when the project has none of that name: "npm run env program", "bun run program".
    private mutating func runScript(_ name: String, _ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int) {
        let verbs = name == "npm" ? ["run", "run-script", "rum", "urn"] : ["run"]
        for start in requests(in: arguments, of: program) where verbs.contains(arguments[start].text) {
            for index in starts(in: arguments[(start + 1)...], of: program) where !isExhausted && (name == "bun" || arguments[index].text == "env") {
                var words = Array(arguments[index...])
                if name == "npm", let end = words.firstIndex(where: { $0.text == "--" }) { words.remove(at: end) }
                run(words, input: input, level: level)
            }
        }
    }

    /// - Returns: `false` when it is asked for something else.
    private mutating func start(
        by runner: Runner, _ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int
    ) -> Bool {
        if runner.verbs.isEmpty {
            launch(by: runner, program, arguments, input: input, level: level)
            return true
        }
        // The first word that looks like it may be the value of an option.
        var ends: [Int] = []
        for start in requests(in: arguments, of: program) {
            for verb in runner.verbs where verb[0] == arguments[start].text {
                if verb.count == 1 { ends.append(start + 1) }
                else { ends += starts(in: arguments[(start + 1)...], of: program).filter { arguments[$0].text == verb[1] }.map { $0 + 1 } }
            }
        }
        for end in ends { launch(by: runner, program, Array(arguments[end...]), input: input, level: level) }
        return !ends.isEmpty
    }

    /// - Parameter rest: options and the program with what it is given
    private mutating func launch(
        by runner: Runner, _ program: ShellWord, _ rest: [ShellWord], input: ShellCommand.Input, level: Int
    ) {
        var (command, values, _) = runner.options.skip(in: rest)
        // These may stand behind the program as well.
        let own = Array(rest.prefix { $0.text != "--" })
        for text in runner.texts.flatMap({ Self.values(of: $0.count == 1 ? $0.first : nil, long: $0, in: own) }) {
            look(atText: [text], by: program, input: input, level: level)
        }
        // Should an option not take a value after all, what looks like one is the program.
        let programs = values.filter { Self.name(of: rest[$0]) != nil }
        if programs.count > 16 { add(.unknownProgram, program) }
        for index in programs.prefix(16) where !isExhausted { run(Array(rest[index...]), input: input, level: level) }
        // Before it are the names of tools.
        if runner.hasNames, let end = command.firstIndex(where: { $0.text == "--" }) { command.removeSubrange(...end) }
        if let option = runner.replacement, let other = Self.values(of: nil, long: option, in: own).last {
            run([other] + command, input: input, level: level)
        }
        if runner.options.takesText {
            look(atText: command, by: program, input: input, level: level)
        } else if command.isEmpty, rest.last?.text == "-", let python = Language("python") {
            code(python, program, [], input: input)
        } else {
            run(command, input: input, level: level)
        }
    }

    /// "env -S 'program option' argument".
    private mutating func split(
        _ text: ShellWord, before rest: [ShellWord], by program: ShellWord, input: ShellCommand.Input, level: Int
    ) {
        var parser = ShellParser(text.bytes, places: text.places, level: level)
        parser.parse()
        guard parser.isUnderstood, parser.commands.count == 1, let command = parser.commands.first else {
            add(.unknownProgram, program, text)
            look(at: text.bytes, places: text.places, level: level)
            return run(rest, input: input, level: level)
        }
        command.words = [program] + command.words + rest
        command.input = input
        look(at: command, level: level)
    }

    /// What "xargs" reads and puts behind its command, or in place of a sign. It can be anything.
    private mutating func withItems(_ rest: [ShellWord], options: [ShellWord], by program: ShellWord) -> [ShellWord] {
        let marks = marks(in: options, by: program), items = Self.items(for: program)
        return marks.isEmpty ? rest + [items] : rest.map { Self.replace(marks, in: $0, with: items) ?? $0 }
    }

    /// The signs that "xargs" and "parallel" put something else in place of.
    private mutating func marks(in options: [ShellWord], by program: ShellWord) -> [[UInt8]] {
        var marks = (Self.values(of: "I", long: "replace", in: options) + Self.values(of: "J", in: options))
        if let mark = marks.first(where: { !$0.isKnown }) { add(.unknownProgram, program, mark) }
        marks += options.filter { $0.text.hasPrefix("-i") && $0.bytes.count > 2 }.map { $0.dropping(2) }
        var signs = marks.map(\.bytes)
        if options.contains(where: { $0.text == "-i" || $0.text == "--replace" }) { signs.append(Array("{}".utf8)) }
        return signs
    }

    /// - Returns: `nil` when there is nothing to replace.
    private static func replace(_ marks: [[UInt8]], in word: ShellWord, with other: ShellWord) -> ShellWord? {
        marks.reduce(nil) { ($0 ?? word).replacing($1, with: other) ?? $0 }
    }

    private static func items(for program: ShellWord) -> ShellWord {
        var word = ShellWord()
        word.append(unknown: ShellWord.Unknown.output, at: program.range.lowerBound)
        word.range = program.range
        return word
    }

    /// "parallel command ::: item item", or with items that are read.
    private mutating func parallel(
        _ rest: [ShellWord], marks: [[UInt8]], by program: ShellWord, input: ShellCommand.Input, level: Int
    ) {
        let end = rest.firstIndex { $0.text.hasPrefix(":::") } ?? rest.count
        let command = Array(rest[..<end])
        if command.isEmpty, end == rest.count { return read(input, by: program, level: level) }
        var items = rest[end...].filter { !$0.text.hasPrefix(":::") }
        if end == rest.count || rest[end...].contains(where: { $0.text.hasPrefix("::::") }) { items.append(Self.items(for: program)) }
        // Of several signs only the last one counts, and "-I rm" would hide what is run.
        for marks in marks.count > 1 ? [marks, []] + marks.map({ [$0] }) : [marks] {
            for item in items where !isExhausted {
                let replaced = command.map { Self.replace(marks, in: $0, with: item) }
                let isReplaced = replaced.contains { $0 != nil }
                let words = isReplaced ? zip(command, replaced).map { $1 ?? $0 } : command + [item]
                run(words[...], level: level)
                look(atText: words, by: program, level: level)
            }
        }
    }

    /// - Returns: `nil` when it depends on something that is not known.
    private static func name(of word: ShellWord) -> String? {
        // Several words, of which only the first is the program: braces that are still there, and output without quotes.
        if word.hasPattern, word.bytes.count > 1, word.bytes.contains(where: { $0 == "{" }) { return nil }
        if word.variables.contains(where: { $0.name == nil && !$0.isQuoted }) || word.looksLikeArray { return nil }
        var name = word.bytes.lastIndex { $0 == "/" }.map { word.bytes[($0 + 1)...] } ?? word.bytes[...]
        // To zsh "=rm" is the path of rm.
        if name.first == "=" { name = name.dropFirst() }
        if name.contains(where: ShellWord.Unknown.contains) { return nil }
        let isTest = name.count == 1 && name.first.map { $0 == "[" } ?? false
        if word.hasPattern, !isTest, name.contains(where: { $0 == "*" || $0 == "?" || $0 == "[" }) { return nil }
        return SpecialFiles.fold(String(decoding: name, as: UTF8.self)[...])
    }

    /// "-c value", "-cvalue", "--long value" or "--long=value", each time it is given.
    /// - Parameters:
    ///   - isShort: the start of the long name is enough, like for git
    ///   - isOneDash: "-long" is the same as "--long", like for go
    private static func values(
        of letter: Character?, long: String = "", isShort: Bool = false, isOneDash: Bool = false, in arguments: [ShellWord]
    ) -> [ShellWord] {
        var result: [ShellWord] = []
        for (index, word) in arguments.enumerated() where word.bytes.first == "-" {
            let text = word.text
            let next = index + 1 < arguments.count ? [arguments[index + 1]] : []
            if text.hasPrefix("--") || isOneDash {
                let dashes = text.hasPrefix("--") ? 2 : 1
                let option = text.dropFirst(dashes).prefix { $0 != "=" }
                guard !option.isEmpty, option == long || isShort && long.hasPrefix(option) else { continue }
                let end = option.utf8.count + dashes
                result += end < word.bytes.count ? [word.dropping(end + 1)] : next
            } else if let letter, let place = text.firstIndex(of: letter) {
                result += text.index(after: place) == text.endIndex ? next : [word.dropping(text[...place].utf8.count)]
            }
        }
        return result
    }

    /// Options of git that name a program.
    private static let gitPrograms: [String: (letter: Character?, long: [String])] = [
        "rebase": ("x", ["exec"]), "difftool": ("x", ["extcmd"]), "grep": ("O", ["open-files-in-pager"]), "archive": (nil, ["exec"]),
        "clone": ("u", ["upload-pack"]), "fetch": (nil, ["upload-pack"]), "pull": (nil, ["upload-pack"]), "ls-remote": (nil, ["upload-pack", "exec"]),
        "push": (nil, ["receive-pack", "exec"]),
    ]

    /// Commands of git that write to the file after "--output", and after which letter.
    private static let gitWriters: [String: Character?] = [
        "diff": nil, "log": nil, "show": nil, "stash": nil, "reflog": nil, "whatchanged": nil, "range-diff": nil, "diff-tree": nil,
        "diff-index": nil, "diff-files": nil, "archive": "o", "format-patch": "o",
    ]

    private mutating func git(_ program: ShellWord, _ arguments: [ShellWord], level: Int) {
        let ownOptions = Helper(short: "Cc", long: ["git-dir", "work-tree", "namespace", "super-prefix", "config-env", "attr-source"])
        let rest = ownOptions.skip(in: arguments).rest
        let settings = arguments.dropLast(rest.count)
        for word in Self.values(of: "c", in: Array(settings)) { gitSetting(word, by: program, level: level) }
        if let word = settings.first(where: { $0.text.hasPrefix("--config-env") }) { add(.unknownProgram, program, word) }
        guard let verb = rest.first else { return }
        let options = rest.dropFirst()
        let verbAndOptions = [program.range, verb.range] + options.prefix { $0.bytes.first == "-" }.map(\.range)
        if let (letter, long) = Self.gitPrograms[verb.text] {
            for text in long.flatMap({ Self.values(of: letter, long: $0, isShort: true, in: Array(options)) }) {
                look(atText: [text], by: program, level: level)
            }
        }
        if let letter = Self.gitWriters[verb.text] {
            Self.values(of: letter, long: "output", isShort: true, in: Array(options)).forEach { write(to: $0) }
        }
        switch verb.text {
        case _ where !verb.isKnown || verb.hasPattern:
            add(.unknownProgram, program, verb)
        case "init", "clone":
            // It can bring hooks along.
            let folders = Self.values(of: nil, long: "template", isShort: true, in: Array(options))
            for word in folders where !["", "/dev/null"].contains(word.text) { add(.runsUnseen, program, word) }
            for word in Self.values(of: "c", long: "config", isShort: true, in: Array(options)) { gitSetting(word, by: program, level: level) }
        case "submodule":
            if let index = options.firstIndex(where: { $0.text == "foreach" }) {
                look(atText: options[(index + 1)...].drop { $0.bytes.first == "-" }.map(\.self), by: program, level: level)
            }
        case "bisect":
            if options.first?.text == "run" { run(options.dropFirst(), level: level) }
        case "filter-branch":
            for word in options { search(word.bytes, places: word.places, isCode: false) }
        case "push", "send-pack":
            if !ValueOptions.gitPush.isTrial(Array(options), letter: "n") { add(.publishes, verbAndOptions) }
        case "subtree", "lfs":
            let words = Array(options)
            for start in starts(in: words, of: program) where words[start].text == "push" { add(.publishes, program, verb, words[start]) }
        case "checkout", "switch", "restore", "stash", "worktree":
            if let words = Self.discards(verb.text, Array(options)) { add(.discards, ([program, verb] + words).map(\.range)) }
        case "clean":
            if !ValueOptions.gitClean.isTrial(Array(options), letter: "n") { add(.deletes, verbAndOptions) }
        case "rm":
            // Without it git keeps what is not committed.
            let given = options.map(\.text)
            let force = options.first { $0.text == "--force" || !$0.text.hasPrefix("--") && $0.text.hasPrefix("-") && $0.text.contains("f") }
            if let force, !given.contains("--cached") { add(.discards, program, verb, force) }
        case "reset":
            // Git takes the start of an option for all of it.
            if let hard = options.first(where: { $0.bytes.count > 2 && "--hard".hasPrefix($0.text) }) { add(.discards, program, verb, hard) }
        case "config":
            guard let file = Self.changedSettings(options) else { break }
            // Any other file is read by nobody but who asks for it.
            if let file, file.text.startsAtRoot || file.text.hasPrefix("~") || Self.values(of: "C", in: Array(settings)).isEmpty {
                write(to: file)
            } else {
                add(.specialFile, program, verb)
            }
        default:
            break
        }
    }

    /// - Parameter arguments: of "git config"
    /// - Returns: `nil` when it only reads, otherwise the file it changes, if one is named.
    private static func changedSettings(_ arguments: ArraySlice<ShellWord>) -> ShellWord?? {
        let actions = ["set": true, "unset": true, "edit": true, "rename-section": true, "remove-section": true, "get": false, "list": false]
        let action = arguments.first.flatMap { actions[$0.text] }
        var options = Array(action == nil ? arguments : arguments.dropFirst())
        // Behind the first word everything is a word, "-f" and "--get" as well.
        let words = ValueOptions.gitConfig.split(options).others
        if let first = words.first, let start = options.firstIndex(where: { $0.range == first.range }) { options.removeSubrange(start...) }
        let texts = ValueOptions.gitConfig.split(options).options.map(\.text)
        if action == false || action == nil && texts.contains(where: { $0.hasPrefix("--get") || $0 == "--list" || $0 == "-l" }) { return nil }
        let changes = ["--unset-all", "--add", "--replace-all", "--edit", "--remove-section", "--rename-section"]
        let isChange = texts.contains { text in
            text.hasPrefix("--") ? changes.contains { $0.hasPrefix(text) } : text.prefix { $0 != "f" }.contains("e")
        }
        guard action == true || isChange || arguments.count > options.count + 1 else { return nil }
        return .some(values(of: "f", long: "file", isShort: true, in: options).last)
    }

    /// Whether what is not committed is gone for good after "checkout" and the like, and which words say so.
    private static func discards(_ verb: String, _ arguments: [ShellWord]) -> [ShellWord]? {
        let end = arguments.firstIndex { $0.text == "--" } ?? arguments.count
        let options = arguments[..<end].filter { $0.bytes.first == "-" && $0.bytes.count > 1 }
        let others = arguments[..<end].filter { $0.bytes.first != "-" }
        // Git takes the start of an option for all of it.
        func option(_ letter: Character?, _ long: String) -> ShellWord? {
            options.first { word in
                let text = word.text
                if text.hasPrefix("--") { return text.count > 3 && "--\(long)".hasPrefix(text) }
                return letter.map(text.prefix { $0 != "s" }.contains) ?? false
            }
        }
        switch verb {
        case "checkout":
            if let force = option("f", "force") ?? option(nil, "ours") ?? option(nil, "theirs") { return [force] }
            if end < arguments.count { return arguments[end...].prefix(2).map(\.self) }
            if option("b", "") ?? option("B", "") ?? option(nil, "orphan") != nil { return nil }
            // "git checkout main file". With one word, git itself has to look whether it is a branch.
            if others.count > 1 { return others.prefix(2).map(\.self) }
            return others.first.map { looksLikeFile($0.text) ? [$0] : nil } ?? nil
        case "switch":
            return (option("f", "force") ?? option(nil, "discard-changes")).map { [$0] }
        case "restore":
            // Only taken back from the next commit; the files stay as they are.
            if option("S", "staged") != nil, option("W", "worktree") == nil { return nil }
            return arguments.isEmpty ? nil : [arguments[0]]
        case "stash":
            return others.first.flatMap { ["drop", "clear"].contains($0.text) ? [$0] : nil }
        default:
            guard let remove = others.first, remove.text == "remove", let force = option("f", "force") else { return nil }
            return [remove, force]
        }
    }

    /// "v1.2" and "feature/x" are branches, "app.ts" and "./x" are not.
    private static func looksLikeFile(_ text: String) -> Bool {
        if text.hasPrefix(".") || text.hasPrefix("/") || text.hasPrefix(":") || text.hasSuffix("/") { return true }
        let name = text.split(separator: "/").last ?? "", ending = name.split(separator: ".").last ?? ""
        guard ending.count < name.count, let first = ending.first else { return false }
        return first.isLetter && ending.allSatisfy { $0.isLetter || $0.isNumber } && (ending.count > 1 || "chmr".contains(ending))
    }

    /// GitHub's own program.
    private mutating func github(_ program: ShellWord, _ arguments: [ShellWord]) {
        for start in starts(in: arguments, of: program) {
            let group = arguments[start], rest = Array(arguments[(start + 1)...])
            if group.text == "api", let method = Self.values(of: "X", long: "method", in: rest).last, method.text.lowercased() == "delete" {
                add(.deletes, program, group, method)
            }
            for verb in starts(in: rest, of: program).map({ rest[$0] }) {
                switch (group.text, verb.text) {
                case (_, "delete"): add(.deletes, program, group, verb)
                case ("pr", "merge"), ("release", "create"), ("release", "upload"): add(.publishes, program, group, verb)
                case ("repo", "create"): if let push = rest.first(where: { $0.text == "--push" }) { add(.publishes, program, group, verb, push) }
                default: break
                }
            }
        }
    }

    /// What cannot be taken back.
    private mutating func judge(_ acts: [Act], _ program: ShellWord, _ arguments: [ShellWord]) {
        let texts = arguments.map(\.text)
        if let trials = Self.name(of: program).flatMap({ Act.trials[$0] }), Self.isTrial(trials, texts) { return }
        for act in acts where act.isComplete(with: texts) {
            if act.isAnywhere {
                if let word = arguments.first(where: { act.isMeant(by: $0.text.lowercased()) }) { add(act.reason, program, word) }
                continue
            }
            for start in starts(in: arguments, of: program) where act.isMeant(by: texts[start]) {
                if act.words.count == 1 {
                    add(act.reason, program, arguments[start])
                } else if let next = starts(in: arguments[(start + 1)...], of: program).first(where: { act.isMeant(by: texts[$0], at: 1) }) {
                    add(act.reason, program, arguments[start], arguments[next])
                }
            }
        }
    }

    private static func isTrial(_ options: Set<String>, _ words: [String]) -> Bool {
        let own = words.prefix { $0 != "--" }
        let given = own.indices.filter { options.contains(own[$0]) }
        // Another one may take it back.
        guard let place = given.first, given.count == 1, own.count(where: { $0.hasPrefix("--dry") || $0.hasPrefix("--no-dry") }) <= 1 else { return false }
        if own[place] == "-n", own.contains(where: { $0.hasPrefix("--dry") || $0.hasPrefix("--no-dry") }) { return false }
        // Behind an option it may be the value of that one.
        return place == 0 || !own[place - 1].hasPrefix("-") || own[place - 1].contains("=")
    }

    /// Everybody can fetch it from then on.
    private mutating func package(_ name: String, _ program: ShellWord, _ arguments: [ShellWord]) {
        guard !Self.isTrial(name, arguments) else { return }
        for start in requests(in: arguments, of: program) {
            if arguments[start].text == "publish" { add(.publishes, program, arguments[start]) }
            if arguments[start].text == "unpublish" { add(.deletes, program, arguments[start]) }
        }
    }

    /// Options of package managers that take no value. A "--no-" says nothing: npm looks for one behind "--no-otp" as well.
    private static let flags: Set = [
        "--provenance", "--json", "--silent", "--force", "--ignore-scripts", "--recursive", "-r", "--no-git-checks", "--build", "--skip-existing",
    ]

    /// "--dry-run", and nothing that takes it back: "--no-dry-run", "--dry-run false", or "--no-dry", which npm reads as the same.
    private static func isTrial(_ name: String, _ arguments: [ShellWord]) -> Bool {
        // Yarn does not know the option and publishes.
        guard name != "yarn", arguments.allSatisfy(\.isKnown) else { return false }
        let texts = arguments.map(\.text)
        guard let trial = texts.prefix(while: { $0 != "--" }).firstIndex(of: "--dry-run") else { return false }
        // "npm publish --otp --dry-run" publishes, with "--dry-run" for the password. Cargo and uv refuse that.
        if trial > 0, name != "cargo", name != "uv" {
            let before = texts[trial - 1]
            guard before.first != "-" || before.contains("=") || flags.contains(before) else { return false }
        }
        let about = texts.filter { text in
            guard text.first == "-" else { return false }
            var option = text.drop { $0 == "-" }.prefix { $0 != "=" }
            while option.hasPrefix("no-") { option = option.dropFirst(3) }
            return !option.isEmpty && ("dry-run".hasPrefix(option) || option.hasPrefix("dry-run"))
        }
        return about.count == 1 && texts[(trial + 1)...].first != "false"
    }

    /// Where the word could be that says what a package manager has to do, also behind "yarn workspace name" and "yarn npm".
    private mutating func requests(in arguments: [ShellWord], of program: ShellWord) -> [Int] {
        var found = starts(in: arguments, of: program), next = 0
        while next < found.count, found.count <= 16 {
            if let count = ["workspace": 2, "workspaces": 2, "npm": 1][arguments[found[next]].text], found[next] + count < arguments.count {
                let rest = found[next] + count
                for start in starts(in: Array(arguments[rest...]), of: program) where !found.contains(rest + start) { found.append(rest + start) }
            }
            next += 1
        }
        if next < found.count { add(.unknownProgram, program) }
        return found
    }

    /// Where the first word behind the options could be. What follows an option may be its value or not.
    private mutating func starts(in arguments: [ShellWord], of program: ShellWord) -> [Int] { starts(in: arguments[...], of: program) }

    private mutating func starts(in arguments: ArraySlice<ShellWord>, of program: ShellWord) -> [Int] {
        var starts: [Int] = []
        for index in arguments.indices where arguments[index].bytes.first != "-" {
            starts.append(index)
            // Nobody writes so many, and each may be looked at in many ways.
            if starts.count > 16 {
                add(.unknownProgram, program)
                break
            }
            if index == arguments.startIndex || arguments[index - 1].bytes.first != "-" { break }
        }
        return starts
    }

    /// "-c key=value". So many of them name a program for git to start that all are read like one.
    private mutating func gitSetting(_ word: ShellWord, by program: ShellWord, level: Int) {
        let name = word.text.prefix { $0 != "=" }, key = name.lowercased()
        var value = word.dropping(name.utf8.count + 1)
        let isShell = value.bytes.first == "!"
        if isShell { value = value.dropping(1) }
        let isScript = key.hasPrefix("include") || key == "core.hookspath" || key == "init.templatedir" || key.hasPrefix("protocol.")
        if key.utf8.contains(where: ShellWord.Unknown.contains) {
            add(.unknownProgram, program, word)
        } else if isScript {
            let harmless = key.hasPrefix("protocol.") ? ["never"] : ["", "/dev/null"]
            if !harmless.contains(value.text) { add(.runsUnseen, program, word) }
        } else if key.hasPrefix("alias."), !isShell {
            let place = value.places.first ?? word.range.lowerBound
            look(at: Array("git ".utf8) + value.bytes, places: [place, place, place, place] + value.places, level: level + 1)
        } else if value.isKnown || !["user.", "author.", "committer.", "color.", "http.", "url."].contains(where: key.hasPrefix) {
            look(at: value.bytes, places: value.places, level: level + 1)
        }
    }

    // MARK: Code

    private mutating func look(atText words: [ShellWord], by program: ShellWord, input: ShellCommand.Input = .none, level: Int) {
        guard let first = words.first else { return }
        // "$(curl …)" as a whole: the script is not even here.
        if first.bytes.first(where: { !$0.isBlank }) == ShellWord.Unknown.output {
            return words.count == 1 && isSetup(first) ? () : add(.runsUnseen, program, first)
        }
        var bytes = first.bytes, places = first.places
        for word in words.dropFirst() {
            bytes.append(32)
            places.append(places.last ?? word.range.lowerBound)
            bytes += word.bytes
            places += word.places
        }
        look(at: bytes, places: places, level: level + 1, input: input)
    }

    private mutating func shell(_ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int) {
        var index = 0, hasText = false, readsInput = false
        while index < arguments.count, let sign = arguments[index].bytes.first, sign == "-" || sign == "+", arguments[index].bytes.count > 1 {
            let option = arguments[index].text
            index += 1
            if option == "--" { break }
            if option.hasPrefix("--") {
                if option == "--rcfile" || option == "--init-file" { index += 1 }
                continue
            }
            if sign == "-", option.contains("c") { hasText = true }
            if option.contains("s") { readsInput = true }
            if option.last == "o" || option.last == "O" { index += 1 }
        }
        if hasText { return look(atText: Array(arguments.dropFirst(index).prefix(1)), by: program, input: input, level: level) }
        guard !readsInput, index < arguments.count, !arguments[index].isInput else { return read(input, by: program, level: level) }
        script(arguments[index], by: program, input: input, level: level)
    }

    private mutating func script(_ file: ShellWord, by program: ShellWord, input: ShellCommand.Input, level: Int) {
        if file.isInput { return read(input, by: program, level: level) }
        if isSetup(file) { return }
        if file.bytes.contains(ShellWord.Unknown.process) || file.text.hasPrefix("/dev/fd/") {
            // Another command writes it, so there is nothing to look at yet.
            add(.runsUnseen, program, file)
        } else if let first = file.bytes.first, ShellWord.Unknown.contains(first), !file.dropping(1).text.startsAtRoot,
            let variable = file.variables.first, variable.name == nil || !variable.isQuoted {
            // It could even be an option, and what follows a command.
            add(.unknownProgram, program, file)
        }
    }

    /// A shell takes its commands from here.
    private mutating func read(_ input: ShellCommand.Input, by program: ShellWord, level: Int) {
        if let text = known(input) { return look(atText: text, by: program, level: level) }
        switch input {
        case .none, .file, .text:
            break
        case .pipe(let source):
            add(.runsUnseen, program)
            // "echo 'rm x' | sh" can be read here after all.
            guard let source, let name = source.words.first.flatMap(Self.name) else { return }
            if name == "echo" || name == "printf" {
                look(atText: Array(source.words.dropFirst()), by: program, level: level)
            } else if name == "cat", case .text(let text) = source.input {
                look(atText: [text], by: program, level: level)
            }
        }
    }

    private mutating func code(_ language: Language, _ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input) {
        if language.hasEval, arguments.first?.text == "eval" { return arguments.dropFirst().forEach { judge($0, by: program) } }
        var index = 0, hasCode = false, changesFiles = false
        options: while index < arguments.count, arguments[index].bytes.first == "-", arguments[index].bytes.count > 1 {
            let word = arguments[index], option = word.text
            index += 1
            if option.hasPrefix("--") {
                let name = option.prefix { $0 != "=" }
                if ["--eval", "--print", "--run"].contains(name), name != option {
                    hasCode = true
                    judge(word.dropping(name.utf8.count + 1), by: program)
                } else if ["--eval", "--print", "--run"].contains(name), index < arguments.count {
                    hasCode = true
                    judge(arguments[index], by: program)
                    index += 1
                } else if ["--require", "--import", "--loader"].contains(option) {
                    index += 1
                }
                continue
            }
            for (position, letter) in option.enumerated().dropFirst() {
                let isLast = position == option.count - 1
                if letter == "i", language.changesFiles {
                    changesFiles = true
                    break
                }
                // "python3 -m json.tool" runs a module that is installed.
                if letter == "m", language.hasModules { return }
                if language.code.contains(letter) {
                    // "node -pe" wants its code after the last of them.
                    if !isLast, language.code.contains(option.last ?? " ") { continue }
                    hasCode = true
                    if isLast, index < arguments.count { judge(arguments[index], by: program) } else { judge(word, by: program) }
                    index += isLast ? 1 : 0
                    break
                }
                if language.values.contains(letter) {
                    index += isLast ? 1 : 0
                    break
                }
            }
        }
        if changesFiles { arguments.dropFirst(index).forEach { write(to: $0) } }
        guard !hasCode else { return }
        if index < arguments.count, !arguments[index].isInput {
            return script(arguments[index], by: program, input: input, level: 0)
        }
        if let text = known(input) { return text.forEach { judge($0, by: program) } }
        if case .pipe = input { add(.runsUnseen, program) }
    }

    /// Only a few words of it are known, so what it is given is never harmless.
    private mutating func powerShell(_ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int) {
        var index = 0
        while index < arguments.count, arguments[index].bytes.first == "-", arguments[index].bytes.count > 1 {
            let option = arguments[index].text.lowercased()
            index += 1
            // The start of an option is enough.
            if "-command".hasPrefix(option) || "-encodedcommand".hasPrefix(option) || option == "-ec" {
                add(.unknownProgram, program, arguments[index - 1])
                return look(atText: Array(arguments[index...]), by: program, input: input, level: level)
            }
            if "-file".hasPrefix(option) { break }
            if !["-noprofile", "-nop", "-nologo", "-noninteractive", "-noni", "-noexit", "-login", "-l", "-mta", "-sta"].contains(option) { index += 1 }
        }
        if index < arguments.count, !arguments[index].isInput { return script(arguments[index], by: program, input: input, level: level) }
        guard let text = known(input) else { return read(input, by: program, level: level) }
        add(.unknownProgram, program)
        look(atText: text, by: program, level: level)
    }

    /// Statements that delete, and the ways out to a shell.
    private mutating func database(_ name: String, _ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int) {
        var variables = DatabaseText.Variables()
        for (index, word) in (arguments + (known(input) ?? [])).enumerated() {
            searchStatements(in: word, isDatabase: true)
            let text = DatabaseText(word.bytes, hasQuotedNames: name == "mysql" || name == "mariadb")
            guard text.commands.count <= 500 else { return add(.unknownProgram, program) }
            for command in text.commands { look(atText: [word.part(command)], by: program, level: level) }
            // In an argument only commands of psql's own read variables. An address has colons as well.
            if index >= arguments.count || word.bytes.contains(UInt8(ascii: "\\")) { variables = variables + text.variables }
            if text.startsUnknown { add(.unknownProgram, program) }
            if text.writesFiles { judgeNames(in: word) }
            // There are more ways out than anybody knows. The words that delete or give rights stand out in all of them.
            search(word.bytes, places: word.places, isCode: true)
        }
        if ["psql", "pgcli", "usql"].contains(name) {
            for setting in Self.values(of: "v", long: "set", isShort: true, in: arguments) + Self.values(of: nil, long: "variable", isShort: true, in: arguments) {
                let parts = setting.bytes.split(separator: UInt8(ascii: "="), maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count > 1 { variables.set(String(decoding: parts[0], as: UTF8.self), to: parts[1]) }
            }
            if variables.hideCommand { add(.unknownProgram, program) }
        }
        for pager in Self.values(of: nil, long: "pager", isShort: true, in: arguments) { look(atText: [pager], by: program, level: level) }
        let files = [("o", "output"), ("L", "log-file"), (nil, "tee")] as [(Character?, String)]
        for file in files.flatMap({ Self.values(of: $0.0, long: $0.1, isShort: true, in: arguments) }) {
            // "-o '|command'"
            if file.bytes.first == "|" { look(atText: [file.dropping(1)], by: program, level: level) } else { write(to: file) }
        }
    }

    /// "drop table", "delete from" and the like, whatever is around them.
    /// - Parameter calls: functions that delete as well
    private mutating func searchStatements(in text: ShellWord, isDatabase: Bool = false, calls: Set<String> = []) {
        let bytes = text.bytes
        var index = 0, last: (text: String, range: Range<Int>) = ("", 0..<0)
        while index < bytes.count, found.count <= 1000 {
            guard bytes[index].isNamePart else {
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, bytes[index].isNamePart { index += 1 }
            let word = index - start > 24 ? "" : String(decoding: bytes[start..<index], as: UTF8.self).lowercased()
            let range = Self.range(start..<index, in: text.places)
            let isStatement = switch (last.text, word) {
            case ("drop", "table"), ("drop", "database"), ("drop", "schema"), ("drop", "column"), ("drop", "owned"), ("truncate", "table"), ("delete", "from"): true
            // "truncate(a, 1)" is a function.
            case ("truncate", _): isDatabase && bytes[last.range.upperBound..<start].allSatisfy { $0.isBlank || $0 == "\"" }
            default: false
            }
            if isStatement {
                add(.deletes, [Self.range(last.range, in: text.places), range])
            } else if calls.contains(word), index < bytes.count, bytes[index] == "(" {
                add(.deletes, [range])
            }
            last = (word, start..<index)
        }
    }

    /// Another language is not understood, but commands and names of files in it stand out.
    private mutating func judge(_ code: ShellWord, by program: ShellWord) {
        // All of it comes from somewhere else.
        if let first = code.bytes.first(where: { !$0.isBlank }), ShellWord.Unknown.contains(first) {
            return add(first == ShellWord.Unknown.variable ? .unknownProgram : .runsUnseen, program, code)
        }
        search(code.bytes, places: code.places, isCode: true)
        searchStatements(in: code)
        let text = code.text.lowercased()
        let writes = ["write", "append", "copy", "rename", "replace", "move", "link", "'w", "\"w", "'a'", "\"a\"", "'a+", "\"a+", "'r+", "\"r+"]
        if writes.contains(where: text.contains) { judgeNames(in: code) }
    }

    /// In code that writes: every name could be the file.
    private mutating func judgeNames(in code: ShellWord) { searchNames(in: code.bytes, places: code.places, isWritten: true) }

    /// Looks for names of special files, whatever happens to them.
    private mutating func searchNames(in bytes: [UInt8], places: [Int]?, isWritten: Bool = false) {
        var count = 0
        let names = bytes.split { "\"'`()[]{}, \n\t;<>|&=".utf8.contains($0) }
        for name in names where isWritten || name.contains(where: { $0 == "." || $0 == "/" }) {
            if isWritten, name.elementsEqual(".profile".utf8), Self.isStyle(bytes[name.endIndex...].prefix(300)) { continue }
            count += 1
            let range = Self.range(name.startIndex..<name.endIndex, in: places)
            guard count <= 5000 else { return add(.unknownProgram, [range]) }
            let text = String(decoding: name, as: UTF8.self)
            let isFound = isWritten ? isSpecial(text, isPattern: false) : SpecialFiles.contain(text, from: Array(folders.prefix(4)))
            if isFound { add(.specialFile, [range]) }
        }
    }

    /// Whether this goes on like ".profile .name { top: 0 }", a rule of a style sheet.
    private static func isStyle(_ rest: ArraySlice<UInt8>) -> Bool {
        guard let start = rest.firstIndex(of: UInt8(ascii: "{")) else { return false }
        guard rest[..<start].allSatisfy({ $0.isNamePart || $0.isBlank || ".,:>+~*#-".utf8.contains($0) }) else { return false }
        let first = rest[(start + 1)...].drop(while: \.isBlank)
        let name = first.prefix { $0.isNamePart || $0 == "-" }
        return !name.isEmpty && first[name.endIndex...].first == ":"
    }

    /// Looks for dangerous words, whatever they mean there.
    private mutating func search(_ bytes: [UInt8], places: [Int]?, isCode: Bool) {
        // In code "push" has to follow at once, in a command there can be options in between.
        var git: Range<Int>?, reset: Range<Int>?
        /// The word before this one, and where it ended.
        var last = (text: "", end: 0)
        var index = 0
        while index < bytes.count {
            guard bytes[index].isNamePart || bytes[index] == "-" else {
                if !isCode, ";&|\n".utf8.contains(bytes[index]) { (git, reset) = (nil, nil) }
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, bytes[index].isNamePart || bytes[index] == "-" { index += 1 }
            guard index - start <= 24 else {
                if isCode { git = nil }
                continue
            }
            let text = String(decoding: bytes[start..<index], as: UTF8.self).lowercased()
            let range = Self.range(start..<index, in: places)
            /// "os" in "os.remove".
            let owner = start > 0 && last.end == start - 1 && bytes[start - 1] == "." ? last.text : ""
            let previous = last.text
            last = (text, index)
            switch text {
            case "rm", "unlink", "shred", "rmtree", "rmsync", "unlinksync", "rmdirsync", "removedirs", "remove_tree", "rm_rf", "rm_r", "rm_f",
                "rimraf":
                add(.deletes, [range])
            // Swift's, not the one of a browser's storage.
            case "removeitem" where !owner.hasSuffix("storage"): add(.deletes, [range])
            case "remove" where ["os", "fs", "fse", "deno"].contains(owner), "delete" where ["file", "dir", "pathname"].contains(owner): add(.deletes, [range])
            case "privileges" where previous == "administrator": add(.administrator, [range])
            case "-delete" where !isCode: add(.deletes, [range])
            case "sudo", "doas": add(.administrator, [range])
            case "chmod", "chown": add(.rights, [range])
            case "su" where !isCode: add(.administrator, [range])
            case "dd" where !isCode: add(.wipesDisk, [range])
            case "diskutil": add(.wipesDisk, [range])
            case _ where text.hasPrefix("mkfs") || text.hasPrefix("newfs"): add(.wipesDisk, [range])
            case "push": if let git { add(.publishes, [git, range]) }
            case "clean": if let git { add(.deletes, [git, range]) }
            case "reset": if git != nil { reset = git }
            case "--hard": if let reset { add(.discards, [reset, range]) }
            default: break
            }
            if text == "git" { git = range } else if isCode { git = nil }
            if found.count > 1000 { return }
        }
    }

    /// Where bytes of a text stand in the command the panel shows.
    private static func range(_ range: Range<Int>, in places: [Int]?) -> Range<Int> {
        guard let places else { return range }
        return places[range.lowerBound]..<max(places[range.lowerBound], places[range.upperBound - 1]) + 1
    }

    // MARK: Files

    /// - Parameter text: what is written, if that is known
    private mutating func write(to word: ShellWord, text: [UInt8]? = nil) {
        let isHarmless = text.map { !Rights.areGiven(in: $0) } ?? false
        if isHarmless ? contain(word.text, isPattern: word.hasPattern) : isSpecial(word.text, isPattern: word.hasPattern) { add(.specialFile, word) }
    }

    /// Whether nobody should write there without a look at what it is.
    private mutating func isSpecial(_ path: String, isPattern: Bool) -> Bool {
        if contain(path, isPattern: isPattern) { return true }
        steps += folders.count
        return SpecialFiles.mayGiveRights(path, from: folders, isPattern: isPattern || foldersArePatterns)
    }

    private static let anyName = String(decoding: [ShellWord.Unknown.output], as: UTF8.self)

    /// Something of any name.
    /// - Parameter folder: `nil` for the one the command runs in
    private mutating func write(into folder: ShellWord?, by program: ShellWord) {
        let path = (folder?.text ?? ".") + "/" + Self.anyName
        if isSpecial(path, isPattern: folder?.hasPattern ?? false) { add(.specialFile, folder ?? program) }
    }

    /// The path in "host:path", which starts in the home folder there.
    private static func remote(_ word: ShellWord) -> ShellWord {
        guard let colon = word.bytes.firstIndex(of: UInt8(ascii: ":")), !word.bytes[..<colon].contains(UInt8(ascii: "/")), colon > 0 else { return word }
        var path = word.dropping(colon + 1)
        if !path.text.startsAtRoot, !path.text.hasPrefix("~") {
            path.bytes = Array("~/".utf8) + path.bytes
            path.places = [word.places[0], word.places[0]] + path.places
        }
        return path
    }

    private mutating func contain(_ path: String, isPattern: Bool) -> Bool {
        steps += folders.count
        if isExhausted || isUnsure && path.utf8.contains(where: ShellWord.Unknown.contains) { return true }
        if foldersAreUnsure, !path.startsAtRoot, !path.hasPrefix("~") { return true }
        return SpecialFiles.contain(path, from: folders, isPattern: isPattern || foldersArePatterns)
    }

    /// Whether "cd" works is not known, so what was before still counts.
    private mutating func change(to word: ShellWord) {
        guard !foldersAreUnsure else { return }
        if word.hasPattern { foldersArePatterns = true }
        for folder in folders.map({ SpecialFiles.path(word.text, from: $0) }) where !folders.contains(folder) { folders.append(folder) }
        foldersAreUnsure = folders.count > 64
    }

    private mutating func writer(_ name: String, _ program: ShellWord, _ arguments: [ShellWord], level: Int) {
        let files = arguments.filter { $0.bytes.first != "-" }
        switch name {
        case "tee", "gtee", "truncate", "gtruncate", "ed", "sponge":
            files.forEach { write(to: $0) }
        case _ where KnownPrograms.editors.contains(name):
            files.forEach { write(to: $0) }
            for word in arguments where word.bytes.first == "+" || word.bytes.first == "-" { edit(word) }
            for word in Self.values(of: "c", long: "cmd", in: arguments) { edit(word) }
        case "cp", "mv", "install", "ditto", "gcp", "gmv", "ginstall":
            let isRecursive = name == "ditto" || arguments.contains { $0.bytes.first == "-" && $0.text.contains { "rRa".contains($0) } }
            copy(name, program, files, into: Self.values(of: "t", long: "target-directory", in: arguments).last, isRecursive: isRecursive)
        case "ln", "gln":
            copy(name, program, files, into: Self.values(of: "t", long: "target-directory", in: arguments).last)
            // What is written to the link later goes to the file. A folder that keeps its name is known by that.
            func ending(_ word: ShellWord?) -> Substring { word?.text.split(separator: "/").last ?? "" }
            for file in files.count > 1 ? files.dropLast() : files[...] {
                write(to: file)
                if files.count == 2, ending(file) != ending(files.last) { write(into: file, by: program) }
            }
        case "scp":
            copy(name, program, ValueOptions.scp.split(arguments).others.map(Self.remote), into: nil, isRecursive: true)
        case "rsync":
            for text in Self.values(of: "e", long: "rsh", in: arguments) + Self.values(of: nil, long: "rsync-path", in: arguments) {
                look(atText: [text], by: program, level: level)
            }
            let (options, others) = ValueOptions.rsync.split(arguments)
            if !ValueOptions.rsync.isTrial(arguments, letter: "n"),
                let option = options.first(where: { option in
                    // "--del" is one of its own, "--delay-updates" deletes nothing.
                    option.text.hasPrefix("--del") && !option.text.hasPrefix("--dela") || option.text.hasPrefix("--remove-s")
                }) {
                add(.deletes, program, option)
            }
            copy(name, program, others.map(Self.remote), into: nil, isRecursive: true)
        case "tar", "gtar", "bsdtar":
            // "tar xf" is "tar -xf".
            var arguments = arguments
            if let first = arguments.first, first.bytes.first != "-", let place = first.places.first {
                arguments[0].bytes.insert(UInt8(ascii: "-"), at: 0)
                arguments[0].places.insert(place, at: 0)
            }
            let options = arguments.map(\.text).filter { $0.hasPrefix("-") }
            func has(_ letters: String, _ long: String...) -> Bool {
                options.contains { $0.hasPrefix("--") ? long.contains(String($0.dropFirst(2))) : $0.contains(where: letters.contains) }
            }
            if has("x", "extract", "get") {
                let folders = Self.values(of: "C", long: "directory", in: arguments) + Self.values(of: nil, long: "cd", in: arguments)
                if folders.isEmpty { write(into: nil, by: program) }
                folders.forEach { write(into: $0, by: program) }
            } else if has("cru", "create", "append", "update") {
                Self.values(of: "f", long: "file", in: arguments).forEach { write(to: $0) }
            }
        case "unzip":
            let isRead = ValueOptions(short: "dPx").split(arguments).options.contains { option in
                option.text.dropFirst().prefix { !"dPx".contains($0) }.contains(where: "ltpvZz".contains)
            }
            if !isRead { write(into: Self.values(of: "d", in: arguments).last, by: program) }
        case "PlistBuddy", "plistbuddy":
            let commands = Self.values(of: "c", in: arguments)
            let isRead = !commands.isEmpty && commands.allSatisfy { word in
                ["print", "help", "exit"].contains(word.text.split(separator: " ").first?.lowercased() ?? "")
            }
            if !isRead, let file = ValueOptions(short: "c").split(arguments).others.last { write(to: file) }
        case "plutil":
            guard let verb = arguments.first?.text, !["-p", "-lint", "-help", "-type"].contains(verb) else { return }
            if let output = Self.values(of: nil, long: "o", isOneDash: true, in: arguments).last { return write(to: output) }
            files.forEach { write(to: $0) }
        case "defaults":
            let words = ValueOptions(long: []).split(arguments).others
            if words.count > 1, ["write", "import", "rename"].contains(words[0].text), words[1].text.contains("/") { write(to: words[1]) }
        case "yq":
            if arguments.contains(where: { $0.text.hasPrefix("--inplace") || !$0.text.hasPrefix("--") && $0.text.hasPrefix("-") && $0.text.contains("i") }) {
                files.forEach { write(to: $0) }
            }
        case "awk", "gawk", "mawk":
            if Self.values(of: "i", long: "include", in: arguments).contains(where: { $0.text == "inplace" }) { files.forEach { write(to: $0) } }
        case "openssl":
            Self.values(of: nil, long: "out", isOneDash: true, in: arguments).forEach { write(to: $0) }
        case "gpg", "gpg2":
            Self.values(of: "o", long: "output", in: arguments).forEach { write(to: $0) }
        case "ssh-keygen":
            // With these it shows or looks for something.
            let isRead = ValueOptions(short: "CNPtbfmOYIVnswzRDMKarE").split(arguments).options.contains { $0.text.prefix { $0 != "f" }.contains(where: "lyeFBL".contains) }
            if !isRead { Self.values(of: "f", in: arguments).forEach { write(to: $0) } }
        case "sed", "gsed":
            let options = arguments.map(\.text).filter { $0.hasPrefix("-") }
            if options.contains(where: { $0.hasPrefix("--in-place") || !$0.hasPrefix("--") && $0.lowercased().contains("i") }) {
                files.forEach { write(to: $0) }
            }
            var scripts = Self.values(of: "e", long: "expression", in: arguments)
            if scripts.isEmpty, let index = arguments.firstIndex(where: { $0.bytes.first != "-" }) {
                scripts.append(arguments[index])
                // "-i .bak" and "-l 5": the first one may only be the value of an option.
                let mayBeValue = index > 0 && "iIl".contains(arguments[index - 1].text.last ?? " ")
                if mayBeValue { scripts += files.dropFirst().prefix(1) }
            }
            scripts.forEach { sed($0) }
        case "curl", "sort", "gsort":
            let files = Self.values(of: "o", long: "output", in: arguments)
            files.forEach { write(to: $0) }
            for folder in Self.values(of: nil, long: "output-dir", in: arguments) {
                write(into: folder, by: program)
                for file in files where isSpecial(folder.text + "/" + file.text, isPattern: folder.hasPattern || file.hasPattern) { add(.specialFile, folder, file) }
            }
        case "wget":
            Self.values(of: "O", long: "output-document", in: arguments).forEach { write(to: $0) }
            Self.values(of: "P", long: "directory-prefix", in: arguments).forEach { write(into: $0, by: program) }
        case "patch":
            if let file = files.first { write(to: file) }
        default:
            break
        }
    }

    /// "cp file… target" and its like.
    /// - Parameters:
    ///   - folder: the target, if it was named in an option
    ///   - isRecursive: whether it takes folders with all that is in them
    private mutating func copy(_ name: String, _ program: ShellWord, _ files: [ShellWord], into folder: ShellWord?, isRecursive: Bool = false) {
        guard let target = folder ?? files.last else { return }
        write(to: target)
        let end = target.text.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        let isFolder = folder != nil || files.count > 2 || ["", "~", ".", ".."].contains(end)
        for source in files where source.range != target.range {
            // What is moved is gone from where it was.
            if name == "mv" || name == "gmv", contain(source.text, isPattern: source.hasPattern) { add(.specialFile, source) }
            // With the "/" it is what is in the folder.
            if ["", ".", ".."].contains(source.text.split(separator: "/", omittingEmptySubsequences: false).last ?? "") { write(into: target, by: program) }
            let copied = source.text.split(separator: "/").last ?? ""
            // "backup" can be a file or a folder, but in ".codex" the name is what counts.
            guard isFolder || !SpecialFiles.isSpecialName(copied) else { continue }
            let path = target.text + "/" + copied, isPattern = source.hasPattern || target.hasPattern
            if isSpecial(path, isPattern: isPattern) { add(.specialFile, source, target) }
            // Of a whole folder nobody sees here what is in it. A link to one of the same name says what it is.
            if name.hasSuffix("ln"), copied == target.text.split(separator: "/").last || isFolder { continue }
            // The project's own one, saved somewhere else, brings nothing new.
            let isOwn = folders.count == 1 && !source.text.startsAtRoot && source.text.split(separator: "/").allSatisfy { $0 == "." || $0 == copied }
            // "launch.json" is a file, and goes into the folder.
            let isFile = !isRecursive && end.isEmpty && copied.dropFirst().contains(".")
            if !isOwn && isSpecial(path + "/" + Self.anyName, isPattern: isPattern) || !isFile && isSpecial(target.text + "/" + Self.anyName, isPattern: isPattern) {
                add(.specialFile, source, target)
            }
        }
    }

    /// A command for vim: "!" starts a program, "w" writes, and "delete()" deletes.
    private mutating func edit(_ command: ShellWord) {
        search(command.bytes, places: command.places, isCode: true)
        judgeNames(in: command)
        if command.text.contains("delete(") { add(.deletes, command) }
    }

    /// "w file" and "s/a/b/w file" write the rest of the line's name. Each "w" could be one.
    private mutating func sed(_ script: ShellWord) {
        for line in script.bytes.split(separator: UInt8(ascii: "\n")) {
            for index in line.indices where line[index] == "w" || line[index] == "W" {
                let name = line[(index + 1)...].drop(while: \.isBlank)
                guard !name.isEmpty, name.count <= 1024 else { continue }
                if isSpecial(String(decoding: name, as: UTF8.self), isPattern: false) { return add(.specialFile, script) }
            }
        }
    }
}

private extension ShellWord {
    /// Nothing of it is known.
    var isUnknown: Bool { !bytes.isEmpty && bytes.allSatisfy(Unknown.contains) }
    /// "-" and its longer names.
    var isInput: Bool { ["-", "/dev/stdin", "/dev/fd/0"].contains(text) }
}

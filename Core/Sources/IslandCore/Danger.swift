import Foundation

/// Why a request has to be held to be allowed.
///
/// Judged by the command or the file names that are shown, never by what the agent says about them. This is a help for
/// the eye and no guarantee: what a script does inside is not looked at.
public struct Danger: Sendable, Equatable {
    /// The worst first.
    public enum Reason: Int, Sendable, CaseIterable {
        case wipesDisk, deletes, discards, runsUnseen, administrator, publishes, specialFile, rights, unknownProgram
    }

    public let reason: Reason
    /// What in the headline makes it dangerous; all of it when the place is not known.
    public let parts: [Range<String.Index>]
    /// The words that were found, for when they are out of sight. At most 60 characters.
    public let excerpt: String
    /// Found among the files of a patch, so the headline does not show it.
    public let isInBody: Bool
}

extension Danger.Reason {
    /// Shown in place of the agent's explanation.
    public var warning: String {
        switch self {
        case .deletes: "Deletes for good, past the Trash"
        case .discards: "Throws away changes that are not committed"
        case .publishes: "Sends commits to the server"
        case .administrator: "Runs with administrator rights"
        case .rights: "Changes who may open or run files"
        case .wipesDisk: "Can wipe a disk"
        case .runsUnseen: "Runs a script nobody has looked at"
        case .unknownProgram: "Hides which program runs"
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
        isInBody = false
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

    init?(editing files: [String], isPatch: Bool, in folder: String?, headline: String) {
        guard let file = files.first(where: { SpecialFiles.contain($0, from: [folder]) }) else { return nil }
        reason = .specialFile
        isInBody = isPatch
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = file.visibleLine.shortened(keepingEnd: true)
    }

    /// A command that is not even text.
    init(unreadable headline: String) {
        reason = .unknownProgram
        isInBody = false
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = headline.shortened(keepingEnd: false)
    }

    static func isFound(in command: String, folder: String?) -> Bool {
        Danger(command: command, in: folder, headline: command) { $0 } != nil
    }

    /// Whether a command that starts like this could be a dangerous one, or start any program. What is not known counts as that.
    static func couldFollow(prefix: String) -> Bool {
        let words = prefix.split(separator: " ", omittingEmptySubsequences: false)
        // One word stands for all a program can do. An option in front of the subcommand hides which one it is, and one at the
        // end takes what follows for itself.
        guard words.count > 1, words.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy(isPlain) }), !words[0].contains("="),
              !words[1].hasPrefix("-"), words.last?.hasPrefix("-") == false else { return true }

        let program = SpecialFiles.fold(words[0].split(separator: "/").last ?? "")
        if Helper.all[program] != nil { return true }
        // "pip3.13" is "pip".
        if let verbs = launchers[program] ?? launchers[String(program.prefix { !$0.isNumber })] {
            let rest = words.dropFirst(["compose", "container"].contains(words[1]) ? 2 : 1)
            guard !verbs.isEmpty, let verb = rest.first, !verb.hasPrefix("-"), !verbs.contains(String(verb)) else { return true }
        }
        return ([""] + tails).contains { isFound(in: "\(prefix) \($0)", folder: nil) }
    }

    private static func isPlain(_ byte: UInt8) -> Bool { byte.isNamePart || "./:@%+=,-".utf8.contains(byte) }

    /// Programs that start any other one, or fetch one and start it: always, or after one of these words.
    private static let launchers: [String: Set<String>] = [
        "npx": [], "pnpx": [], "bunx": [], "uvx": [], "pipx": ["run", "install"],
        "npm": ["exec", "x", "install", "i", "add"], "pnpm": ["exec", "dlx", "install", "i", "add"], "yarn": ["exec", "dlx", "install", "add"],
        "bun": ["x", "exec", "install", "i", "add"], "uv": ["run", "tool", "pip", "add"], "pip": ["install"], "poetry": ["run", "add"],
        "pipenv": ["run", "install"], "pdm": ["run", "add"], "rye": ["run", "add"], "hatch": ["run"], "conda": ["run", "install"],
        "mamba": ["run", "install"], "brew": ["install", "reinstall", "tap"], "cargo": ["install", "run"], "gem": ["install"],
        "bundle": ["exec", "add"], "go": ["run", "install", "get"], "swift": ["run"], "deno": ["run", "x", "serve", "install"],
        "gh": ["alias", "extension"], "rbenv": ["exec"], "pyenv": ["exec"], "nvm": ["exec", "run"], "fnm": ["exec"], "volta": ["run"],
        "mise": ["exec", "x"], "asdf": ["exec"], "devbox": ["run"], "direnv": ["exec"], "nix": ["run", "shell", "develop"], "nix-shell": [],
        "docker": ["run", "exec"], "podman": ["run", "exec"], "kubectl": ["run", "exec", "debug"], "op": ["run"], "doppler": ["run"],
        "dotenv": [], "cross-env": [], "concurrently": [], "nodemon": [], "entr": [], "watchexec": [], "flock": [], "tmux": [], "screen": [],
        "expect": [], "osascript": [], "open": [], "at": [], "crontab": [], "launchctl": [], "gdb": [], "lldb": [], "chroot": [], "strace": [],
        "dtruss": [], "source": [], ".": [], "function": [],
        // Through an option.
        "make": [], "gmake": [], "tar": [], "bsdtar": [], "gtar": [], "zip": [], "sqlite": [], "man": [], "less": [], "more": [], "vi": [],
        "vim": [], "nvim": [], "ex": [], "view": [], "emacs": [], "nano": [], "psql": [], "mysql": [], "ftp": [], "sftp": [],
    ]

    /// Ends that make a command dangerous, one for each way it is recognized above.
    private static let tails = [
        "rm x", "'rm x'", "'; rm x'", "-c 'rm x'", "-e 'rm x'", "-x 'rm x'", "-x rm", "-exec rm x ;", "-delete", "--exec 'rm x'",
        "--upload-pack 'rm x'", "-u 'rm x'", "-O 'rm x'", "-S 'rm x'", "-oProxyCommand='rm x'", "run rm x", "foreach 'rm x'",
        "push", "--hard", "clean", "x y", "a='rm x'", "'system(\"rm x\")'", "eraseDisk x", "$x",
        "~/.zshrc", "-i ~/.zshrc", "-o ~/.zshrc", "--output=~/.zshrc", "-O ~/.zshrc", "-e 'w ~/.zshrc'", "'print > \"~/.zshrc\"'",
        "-c core.hookspath=x", "--template x", "<<< 'rm x'",
    ]

    /// The files a patch in the format of Codex changes.
    static func files(ofPatch patch: String) -> [String] {
        patch.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.drop(while: \.isWhitespace)
            for mark in ["*** Update File: ", "*** Add File: ", "*** Delete File: ", "*** Move to: "] where line.hasPrefix(mark) {
                return line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
    }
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

private extension UInt8 {
    var isBlank: Bool { self == 32 || self == 9 || self == 10 }
}

// MARK: Files

/// Files that run by themselves later, or give an agent more rights.
enum SpecialFiles {
    private static let names: Set<String> = [
        ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".profile", ".envrc", ".gitconfig", ".mcp.json", ".claude.json",
    ]
    /// With everything in them, wherever they are.
    private static let folders = [
        ".ssh", ".config/fish", ".config/git", ".git/hooks", ".husky", ".claude/hooks", ".gemini", "library/launchagents", "library/launchdaemons",
        "application support/agentisland",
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
        let isAbsolute = path.hasPrefix("/") || path.hasPrefix("~") || folder?.hasPrefix("/") ?? false
        return (isAbsolute ? "/" : "") + resolve(path, from: folder).joined(separator: "/")
    }

    /// Whether a file of this name is special wherever it is.
    static func isSpecialName(_ name: Substring) -> Bool { names.contains(fold(name)) }

    private static func resolve(_ path: String, from folder: String?) -> [String] {
        var full = path
        if path == "~" || path.hasPrefix("~/") {
            full = NSHomeDirectory() + path.dropFirst()
        } else if !path.hasPrefix("/"), let folder {
            full = folder + "/" + path
        }
        var parts: [String] = []
        for part in full.split(separator: "/") where part != "." {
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

    init(folder: String?) {
        folders = [folder]
        for (name, value) in [("HOME", "~"), ("PWD", folder ?? "."), ("SHELL", "/bin/zsh")] {
            var word = ShellWord()
            word.bytes = Array(value.utf8)
            word.places = word.bytes.map { _ in 0 }
            variables[name] = [word]
        }
    }

    /// - Parameter places: where each byte stands in the command the panel shows; `nil` when this is that command.
    mutating func look(at bytes: [UInt8], places: [Int]? = nil, level: Int = 0, input: ShellCommand.Input = .none) {
        var parser = ShellParser(bytes, places: places, level: level)
        parser.parse()
        for command in parser.commands { look(at: command, level: level) }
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
            run(words.flatMap(\.self), input: command.input, level: level)
            targets.forEach { write(to: $0) }
            // "$A rm": whether A was really set is not known, and without it this is "rm".
            for (index, word) in command.words.enumerated() {
                guard !isExhausted, word.firstQuoted == nil, word.isUnknown, word.variables.allSatisfy({ $0.name != nil }) else { break }
                run(words[(index + 1)...].flatMap(\.self), input: command.input, level: level)
            }
        }
        isUnsure = outer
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
        "EDITOR", "VISUAL", "PAGER", "GIT_EDITOR", "GIT_SEQUENCE_EDITOR", "GIT_PAGER", "GIT_SSH", "GIT_SSH_COMMAND", "GIT_EXTERNAL_DIFF",
        "GIT_ASKPASS", "GIT_PROXY_COMMAND", "SSH_ASKPASS", "PROMPT_COMMAND",
    ]
    private static let scriptVariables: Set<String> = [
        "BASH_ENV", "ZDOTDIR", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_TEMPLATE_DIR", "GIT_EXEC_PATH", "DYLD_INSERT_LIBRARIES",
    ]

    private mutating func learn(_ name: String, _ value: ShellWord?) {
        let known = variables[name, default: []]
        guard !known.contains(where: { $0?.bytes == value?.bytes && $0?.hasPattern == value?.hasPattern }) else { return }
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
                    current.variables.append(.init(name: next.name, isQuoted: known.isQuoted))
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

        switch name {
        case "rm", "unlink", "shred":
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
            if name == "scp" { return Self.values(of: "S", in: arguments).forEach { look(atText: [$0], by: program, level: level) } }
            guard name == "ssh" else { return }
            let rest = Helper(short: "bBcDeEFiIJLlmoOpPQRSwW", long: []).skip(in: arguments).rest.dropFirst()
            if rest.isEmpty { return read(input, by: program, level: level) }
            look(atText: Array(rest), by: program, level: level)
        case "trap":
            if let text = arguments.first(where: { $0.bytes.first != "-" }) { look(atText: [text], by: program, level: level) }
        case "alias":
            for word in arguments {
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
            for file in texts.flatMap(Danger.files(ofPatch:)) where contain(file, isPattern: false) { add(.specialFile, program) }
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
            return Self.values(of: "c", long: "command", in: arguments).forEach { look(atText: [$0], by: program, level: level) }
        }
        let (rest, values, assignments) = helper.skip(in: arguments)
        // Should an option not be known here, what looks like its value is the program.
        for index in values where Self.name(of: arguments[index]) != nil { run(arguments[index...], level: level) }
        let options = Array(arguments.dropLast(rest.count))
        if name == "parallel" {
            let marks = marks(in: options, by: program) + [Array("{}".utf8)]
            return parallel(rest, marks: marks, by: program, input: input, level: level)
        }
        if helper.takesText { return rest.isEmpty ? read(input, by: program, level: level) : look(atText: rest, by: program, level: level) }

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
        if word.variables.contains(where: { $0.name == nil && !$0.isQuoted }) { return nil }
        var name = word.bytes.lastIndex { $0 == "/" }.map { word.bytes[($0 + 1)...] } ?? word.bytes[...]
        // To zsh "=rm" is the path of rm.
        if name.first == "=" { name = name.dropFirst() }
        if name.contains(where: ShellWord.Unknown.contains) { return nil }
        let isTest = name.count == 1 && name.first.map { $0 == "[" } ?? false
        if word.hasPattern, !isTest, name.contains(where: { $0 == "*" || $0 == "?" || $0 == "[" }) { return nil }
        return SpecialFiles.fold(String(decoding: name, as: UTF8.self)[...])
    }

    /// "-c value", "-cvalue", "--long value" or "--long=value", each time it is given.
    /// - Parameter isShort: the start of the long name is enough, like for git
    private static func values(of letter: Character?, long: String = "", isShort: Bool = false, in arguments: [ShellWord]) -> [ShellWord] {
        var result: [ShellWord] = []
        for (index, word) in arguments.enumerated() where word.bytes.first == "-" {
            let text = word.text
            let next = index + 1 < arguments.count ? [arguments[index + 1]] : []
            if text.hasPrefix("--") {
                let option = text.dropFirst(2).prefix { $0 != "=" }
                guard !option.isEmpty, option == long || isShort && long.hasPrefix(option) else { continue }
                let end = option.utf8.count + 2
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
        case "push":
            add(.publishes, verbAndOptions)
        case "clean":
            add(.deletes, verbAndOptions)
        case "reset":
            // Git takes the start of an option for all of it.
            if let hard = options.first(where: { $0.bytes.count > 2 && "--hard".hasPrefix($0.text) }) { add(.discards, program, verb, hard) }
        case "config":
            let texts = options.map(\.text)
            let changes = [
                "set", "unset", "edit", "--unset", "--unset-all", "--add", "--replace-all", "--edit", "-e", "--remove-section", "--rename-section",
            ]
            let reads = texts.contains { $0.hasPrefix("--get") || ["--list", "-l", "get", "list"].contains($0) }
            if !reads, texts.contains(where: changes.contains) || texts.filter({ !$0.hasPrefix("-") }).count > 1 { add(.specialFile, program, verb) }
        default:
            break
        }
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

    private mutating func look(atText words: [ShellWord], by program: ShellWord, level: Int) {
        guard let first = words.first else { return }
        // "$(curl …)" as a whole: the script is not even here.
        if first.bytes.first(where: { !$0.isBlank }) == ShellWord.Unknown.output { return add(.runsUnseen, program, first) }
        var bytes = first.bytes, places = first.places
        for word in words.dropFirst() {
            bytes.append(32)
            places.append(places.last ?? word.range.lowerBound)
            bytes += word.bytes
            places += word.places
        }
        look(at: bytes, places: places, level: level + 1)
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
        if hasText { return look(atText: Array(arguments.dropFirst(index).prefix(1)), by: program, level: level) }
        guard !readsInput, index < arguments.count, !arguments[index].isInput else { return read(input, by: program, level: level) }
        script(arguments[index], by: program, input: input, level: level)
    }

    private mutating func script(_ file: ShellWord, by program: ShellWord, input: ShellCommand.Input, level: Int) {
        if file.isInput { return read(input, by: program, level: level) }
        if file.bytes.contains(ShellWord.Unknown.process) || file.text.hasPrefix("/dev/fd/") {
            // Another command writes it, so there is nothing to look at yet.
            add(.runsUnseen, program, file)
        } else if let first = file.bytes.first, ShellWord.Unknown.contains(first), !file.dropping(1).text.hasPrefix("/"),
            let variable = file.variables.first, variable.name == nil || !variable.isQuoted {
            // It could even be an option, and what follows a command.
            add(.unknownProgram, program, file)
        }
    }

    /// A shell takes its commands from here.
    private mutating func read(_ input: ShellCommand.Input, by program: ShellWord, level: Int) {
        switch input {
        case .none, .file:
            break
        case .text(let text):
            look(atText: [text], by: program, level: level)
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
        switch input {
        case .none, .file: break
        case .text(let text): judge(text, by: program)
        case .pipe: add(.runsUnseen, program)
        }
    }

    /// Another language is not understood, but commands and names of files in it stand out.
    private mutating func judge(_ code: ShellWord, by program: ShellWord) {
        // All of it comes from somewhere else.
        if let first = code.bytes.first(where: { !$0.isBlank }), ShellWord.Unknown.contains(first) {
            return add(first == ShellWord.Unknown.variable ? .unknownProgram : .runsUnseen, program, code)
        }
        search(code.bytes, places: code.places, isCode: true)
        let text = code.text
        if text.contains("write") || ["'w", "\"w", "'a'", "\"a\""].contains(where: text.contains) { judgeNames(in: code) }
    }

    /// In code that writes: every name could be the file.
    private mutating func judgeNames(in code: ShellWord) { searchNames(in: code.bytes, places: code.places, isWritten: true) }

    /// Looks for names of special files, whatever happens to them.
    private mutating func searchNames(in bytes: [UInt8], places: [Int]?, isWritten: Bool = false) {
        var count = 0
        let names = bytes.split { "\"'`()[]{}, \n\t;<>|&=".utf8.contains($0) }
        for name in names where isWritten || name.contains(where: { $0 == "." || $0 == "/" }) {
            count += 1
            let range = Self.range(name.startIndex..<name.endIndex, in: places)
            guard count <= 5000 else { return add(.unknownProgram, [range]) }
            let text = String(decoding: name, as: UTF8.self)
            let isSpecial = isWritten ? contain(text, isPattern: false) : SpecialFiles.contain(text, from: Array(folders.prefix(4)))
            if isSpecial { add(.specialFile, [range]) }
        }
    }

    /// Looks for dangerous words, whatever they mean there.
    private mutating func search(_ bytes: [UInt8], places: [Int]?, isCode: Bool) {
        // In code "push" has to follow at once, in a command there can be options in between.
        var git: Range<Int>?, reset: Range<Int>?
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
            switch text {
            case "rm", "unlink", "shred", "rmtree", "rmsync", "unlinksync": add(.deletes, [range])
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

    private mutating func write(to word: ShellWord) {
        if contain(word.text, isPattern: word.hasPattern) { add(.specialFile, word) }
    }

    private mutating func contain(_ path: String, isPattern: Bool) -> Bool {
        steps += folders.count
        if isExhausted || isUnsure && path.utf8.contains(where: ShellWord.Unknown.contains) { return true }
        if foldersAreUnsure, !path.hasPrefix("/"), !path.hasPrefix("~") { return true }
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
        case "tee", "gtee", "truncate", "gtruncate", "ed", "ex", "vi", "vim", "nvim":
            files.forEach { write(to: $0) }
        case "cp", "mv", "ln", "install", "rsync", "ditto", "gcp", "gmv", "ginstall":
            if name == "rsync" {
                for text in Self.values(of: "e", long: "rsh", in: arguments) + Self.values(of: nil, long: "rsync-path", in: arguments) {
                    look(atText: [text], by: program, level: level)
                }
            }
            let folder = Self.values(of: "t", long: "target-directory", in: name == "rsync" ? [] : arguments).last
            guard let target = folder ?? files.last else { return }
            write(to: target)
            let end = target.text.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
            let isFolder = folder != nil || files.count > 2 || ["", "~", ".", ".."].contains(end)
            for source in files where source.range != target.range {
                // What is moved is gone from where it was.
                if name == "mv" || name == "gmv" { write(to: source) }
                let copied = source.text.split(separator: "/").last ?? ""
                // "backup" can be a file or a folder, but in ".codex" the name is what counts.
                guard isFolder || !SpecialFiles.isSpecialName(copied) else { continue }
                if contain(target.text + "/" + copied, isPattern: source.hasPattern || target.hasPattern) { add(.specialFile, source, target) }
            }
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
            Self.values(of: "o", long: "output", in: arguments).forEach { write(to: $0) }
        case "wget":
            Self.values(of: "O", long: "output-document", in: arguments).forEach { write(to: $0) }
        case "patch":
            if let file = files.first { write(to: file) }
        default:
            break
        }
    }

    /// "w file" and "s/a/b/w file" write the rest of the line's name. Each "w" could be one.
    private mutating func sed(_ script: ShellWord) {
        for line in script.bytes.split(separator: UInt8(ascii: "\n")) {
            for index in line.indices where line[index] == "w" || line[index] == "W" {
                let name = line[(index + 1)...].drop(while: \.isBlank)
                guard !name.isEmpty, name.count <= 1024 else { continue }
                if contain(String(decoding: name, as: UTF8.self), isPattern: false) { return add(.specialFile, script) }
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

/// A program that starts the one named after its own options.
private struct Helper {
    /// Options that are followed by a value.
    let short: String
    let long: Set<String>
    /// Words between the options and the program.
    var others = 0
    /// Puts its words together and gives them to a shell.
    var takesText = false
    /// Which "a=b" before the program sets a variable. Everywhere else that is the name of a program.
    var takes = Variables.none

    enum Variables { case none, valid, any }

    static let all: [String: Helper] = {
        var all: [String: Helper] = [
            "env": .init(short: "uCPS", long: ["unset", "chdir", "split-string"], takes: .any),
            "exec": .init(short: "a", long: []),
            "time": .init(short: "fo", long: ["format", "output"], takes: .valid),
            "nice": .init(short: "n", long: ["adjustment"]),
            "ionice": .init(short: "cnp", long: ["class", "classdata"]),
            "stdbuf": .init(short: "ioe", long: ["input", "output", "error"]),
            "timeout": .init(short: "sk", long: ["signal", "kill-after"], others: 1),
            "caffeinate": .init(short: "tw", long: []),
            "arch": .init(short: "", long: ["arch", "d", "e"]),
            "repeat": .init(short: "", long: [], others: 1, takes: .valid),
            "nocorrect": .init(short: "", long: [], takes: .valid),
            "xcrun": .init(short: "", long: ["sdk", "toolchain"]),
            "sandbox-exec": .init(short: "fnpD", long: []),
            "script": .init(short: "tTF", long: [], others: 1),
            "sudo": .init(short: "ugpCcrtTUDRh", long: [
                "user", "group", "host", "prompt", "chdir", "chroot", "close-from", "role", "type", "command-timeout", "other-user", "login-class",
            ], takes: .any),
            "doas": .init(short: "Cau", long: []),
            "su": .init(short: "", long: [], takesText: true),
            "xargs": .init(
                short: "IJELnPRSsda", long: ["arg-file", "delimiter", "max-lines", "max-args", "max-procs", "max-chars", "process-slot-var"]
            ),
            "watch": .init(short: "n", long: ["interval"], takesText: true),
            "parallel": .init(short: "jIknNLsaSC", long: ["jobs", "arg-file", "delay", "timeout", "colsep"], takesText: true),
            "eval": .init(short: "", long: [], takesText: true),
        ]
        for name in ["command", "builtin", "nohup", "setsid", "noglob", "unbuffer", "busybox", "-"] {
            all[name] = .init(short: "", long: [])
        }
        // As Homebrew calls them.
        for name in ["time", "nice", "stdbuf", "timeout", "env", "xargs"] { all["g" + name] = all[name] }
        return all
    }()

    /// - Returns: the program with what it is given, where values of options and other words before it are, and the variables
    ///   set there.
    func skip(in arguments: [ShellWord]) -> (rest: [ShellWord], values: [Int], assignments: [(name: String, value: ShellWord)]) {
        var index = 0, values: [Int] = []
        var assignments: [(name: String, value: ShellWord)] = []
        while index < arguments.count {
            let word = arguments[index], text = word.text
            index += 1
            if text == "--" { break }
            if text.hasPrefix("-"), text != "-" {
                let letters = text.dropFirst(text.hasPrefix("--") ? 2 : 1)
                var hasValue = long.contains(String(letters))
                // A value can be right behind its letter.
                if !hasValue, !text.hasPrefix("--"), let value = letters.firstIndex(where: short.contains) {
                    hasValue = letters.index(after: value) == letters.endIndex
                }
                if hasValue {
                    values.append(index)
                    index += 1
                }
            } else if let (name, value, _) = variable(in: word) {
                assignments.append((name, value))
            } else if takes == .any, let end = word.bytes.firstIndex(of: UInt8(ascii: "=")), end > 0,
                !word.bytes[..<end].contains(where: ShellWord.Unknown.contains) {
                // Also with a name that no shell would take.
            } else if text != "-" {
                index -= 1
                break
            }
        }
        values += index..<index + others
        index += others
        while others > 0, index < arguments.count, let (name, value, _) = variable(in: arguments[index]) {
            assignments.append((name, value))
            index += 1
        }
        return (Array(arguments.dropFirst(index)), values.filter { $0 < arguments.count }, assignments)
    }

    private func variable(in word: ShellWord) -> (name: String, value: ShellWord, isAddition: Bool)? {
        switch takes {
        case .none: nil
        case .valid: word.assignment
        case .any: word.textAssignment
        }
    }
}

/// A program that runs code in another language.
private struct Language {
    /// Options with code.
    let code: String
    /// Options with another value.
    let values: String
    var hasModules = false
    /// "deno eval …".
    var hasEval = false
    var changesFiles = false

    init?(_ name: String) {
        // "python3.12" is python as well.
        switch String(name.reversed().drop { $0.isNumber || $0 == "." || $0 == "-" }.reversed()) {
        case "python", "pythonw", "pypy": (code, values, hasModules) = ("c", "WX", true)
        case "perl": (code, values, changesFiles) = ("eE", "IMmF", true)
        case "ruby": (code, values, changesFiles) = ("e", "rICEF", true)
        case "node", "bun": (code, values) = ("ep", "r")
        case "deno": (code, values, hasEval) = ("", "", true)
        case "php": (code, values) = ("rBE", "dfcz")
        case "osascript": (code, values) = ("e", "ls")
        case "lua", "luajit", "rscript": (code, values) = ("e", "l")
        default: return nil
        }
    }
}
